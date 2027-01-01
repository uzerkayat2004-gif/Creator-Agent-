#!/usr/bin/env python3
"""Creator Agent local browser daemon.

Runs strictly on loopback (127.0.0.1:<ephemeral-port>) with a bearer token passed
ONLY via environment variable CREATOR_BROWSER_TOKEN (never written to disk).

Design invariants:
- Agent requests use temporary profiles. Owners select local persistent storage
  with tabs grouped by project and role.
- Never attaches to or modifies the user's personal Chrome/Edge profile.
- One ordered Playwright thread per active project/role, bounded by available capacity.
- Lazy launch + LRU cap + idle sleep
  (10 min for background headless profiles) to keep RAM usage lean on 16 GB PCs.
- Pop-out visible window mode uses a full Chromium/Chrome/Edge executable
  (never chrome-headless-shell) on the EXACT same persistent profile.
- SSRF guard validates both initial navigations and top-level redirects against
  loopback, RFC1918, link-local/metadata, reserved IPs, and non-http(s) schemes.
- Never solves or bypasses CAPTCHAs, 2FA, or login gates; surfaces blocker hints
  so the creator can click "Pop out window" and take control manually.
- All extracted page content is tagged untrusted=True (prompt-injection boundary).
"""

from __future__ import annotations

import base64
import hashlib
import concurrent.futures
import hmac
import ipaddress
import itertools
import json
import os
import re
import shutil
import signal
import socket
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

VIEWPORT_W = 1280
VIEWPORT_H = 800
MAX_ELEMENTS = 140
MAX_CONSOLE_ERRORS = 20
_PAGE_GENERATIONS = itertools.count(time.monotonic_ns() // 1000)


def default_capacity() -> int:
    """Leave headroom for the editor and local model processes on small PCs."""
    cores = os.cpu_count() or 2
    if os.name != "nt":
        return min(2, cores)
    import ctypes

    # MEMORYSTATUSEX: two DWORDs followed by seven DWORDLONGs on Windows.
    info = (ctypes.c_uint64 * 8)()
    info[0] = ctypes.sizeof(info)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(info)):
        return 2
    available_gib = info[2] / (1024 ** 3)
    return max(1, min(5, cores // 2, int(available_gib / 1.5)))


DEFAULT_MAX_ACTIVE = default_capacity()
DEFAULT_IDLE_SEC = 600
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


def _safe_segment(raw: str, fallback: str = "default") -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9_-]+", "_", (raw or "").strip()).strip("_")
    return (cleaned[:64] or fallback)


def _profile_key(project_id: str, role: str) -> str:
    return f"{_safe_segment(project_id, 'home')}__{_safe_segment(role, 'manager')}"


def is_safe_public_url(raw_url: str, *, allow_blank: bool = False) -> tuple[bool, str]:
    text = (raw_url or "").strip()
    if allow_blank and text in ("", "about:blank"):
        return True, "about:blank"
    if not text:
        return False, "URL is empty."
    if not re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*://", text):
        text = "https://" + text
    try:
        parsed = urllib.parse.urlparse(text)
    except Exception:
        return False, "Invalid URL."
    if parsed.scheme not in ("http", "https"):
        return False, "Only http:// and https:// URLs are allowed."
    if parsed.username or parsed.password:
        return False, "URLs with embedded credentials are blocked."
    host = (parsed.hostname or "").strip().lower()
    if not host or host in ("localhost", "ip6-localhost") or host.endswith((".local", ".internal")):
        return False, "Local/internal hostnames are blocked."
    # Check raw IP literals first, then DNS resolution.
    try:
        literal_ip = ipaddress.ip_address(host)
        if _is_blocked_ip(literal_ip):
            return False, f"Blocked non-public IP address: {host}."
    except ValueError:
        try:
            infos = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
        except Exception:
            return False, f"Could not resolve hostname: {host}"
        for info in infos:
            try:
                ip = ipaddress.ip_address(info[4][0])
                if _is_blocked_ip(ip):
                    return False, f"Blocked non-public IP address for {host}."
            except ValueError:
                return False, "Invalid resolved IP address."
    return True, parsed.geturl()


_NAT64 = ipaddress.ip_network("64:ff9b::/96")


def _is_blocked_ip(ip: Any) -> bool:
    # Some networks reach IPv4 sites through an IPv6 address that carries the
    # real one in its last four bytes. Judge the address it leads to.
    if ip.version == 6:
        inner = ip.ipv4_mapped or (ipaddress.ip_address(int(ip) & 0xFFFFFFFF) if ip in _NAT64 else None)
        if inner is not None:
            ip = ipaddress.IPv4Address(int(inner))
    return bool(
        ip.is_private
        or ip.is_loopback
        or ip.is_link_local
        or ip.is_reserved
        or ip.is_multicast
        or ip.is_unspecified
    )


# Where the creator signs in to each site, and the cookie that shows it worked.
# Only the cookie's name is ever looked at, never its value.
SIGN_IN_SITES: dict[str, tuple[str, str, frozenset[str]]] = {
    "x": ("https://x.com/i/flow/login", "https://x.com", frozenset({"auth_token"})),
    "linkedin": ("https://www.linkedin.com/login", "https://www.linkedin.com", frozenset({"li_at"})),
    "youtube": ("https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F",
                "https://www.youtube.com", frozenset({"SID", "__Secure-1PSID"})),
    "google": ("https://accounts.google.com/", "https://accounts.google.com", frozenset({"SID", "__Secure-1PSID"})),
    "instagram": ("https://www.instagram.com/accounts/login/", "https://www.instagram.com", frozenset({"sessionid"})),
    "facebook": ("https://www.facebook.com/login", "https://www.facebook.com", frozenset({"c_user"})),
    "tiktok": ("https://www.tiktok.com/login", "https://www.tiktok.com", frozenset({"sessionid"})),
    "threads": ("https://www.threads.com/login/", "https://www.threads.com", frozenset({"sessionid"})),
}

# Only an owner confirmation can stage a draft. No action in this flow
# clicks a final share, post, send, schedule or publish button.
COMPOSERS = {
    "x": "https://x.com/compose/post",
    "linkedin": "https://www.linkedin.com/feed/?shareActive=true",
    "youtube": "https://studio.youtube.com/",
    "instagram": "https://www.instagram.com/",
    "facebook": "https://www.facebook.com/",
    "threads": "https://www.threads.com/",
    "tiktok": "https://www.tiktok.com/tiktokstudio/upload",
}

COMPOSER_FALLBACKS = {
    "tiktok": "https://www.tiktok.com/upload",
}

_VIDEO_EXTS = frozenset({".mp4", ".mov", ".webm", ".m4v"})
_IMAGE_EXTS = frozenset({".jpg", ".jpeg", ".png"})
_MEDIA_EXTS = _VIDEO_EXTS | _IMAGE_EXTS
_NEVER_CLICK_IN_COMPOSER = re.compile(
    r"^\s*(?:post|post now|publish|publish now|share|share now|submit|send|"
    r"schedule|next|done|tweet|repost|confirm|delete|discard|continue)\s*$",
    re.I,
)

_MEDIA_SELECTORS: dict[str, tuple[str, ...]] = {
    "x": ('input[data-testid="fileInput"]',),
    "linkedin": ('[role="dialog"] input[type="file"]',),
    "youtube": (
        'ytcp-uploads-file-picker input[type="file"]',
        'input[type="file"][name="Filedata"]',
        'input[type="file"][accept*="video"]',
        'input[type="file"]',
    ),
    "instagram": (
        '[role="dialog"] input[type="file"]',
        'input[type="file"][accept*="video"]',
        'input[type="file"]',
    ),
    "tiktok": (
        'input[type="file"][accept*="video"]',
        'input[type="file"]',
    ),
    "threads": (
        '[role="dialog"] input[type="file"]',
        'input[type="file"]',
    ),
    "facebook": (
        '[role="dialog"] input[type="file"][accept*="video"]',
        '[role="dialog"] input[type="file"]',
    ),
}

_DRAFT_SELECTORS: dict[str, tuple[str, ...]] = {
    "x": ('[data-testid="tweetTextarea_0"][contenteditable="true"]',),
    "linkedin": (
        '[role="dialog"] .ql-editor[contenteditable="true"]',
        '[role="dialog"] [contenteditable="true"][role="textbox"]',
    ),
    "youtube": (
        '#description-textarea #textbox[contenteditable="true"]',
        'ytcp-video-description #textbox[contenteditable="true"]',
        '#textbox[contenteditable="true"][aria-label*="tell viewers" i]',
        '#textbox[contenteditable="true"][aria-label*="description" i]',
    ),
    "instagram": (
        '[role="dialog"] [aria-label*="Write a caption" i][contenteditable="true"]',
        '[role="dialog"] textarea[aria-label*="Write a caption" i]',
        '[role="dialog"] [contenteditable="true"][role="textbox"]',
    ),
    "tiktok": (
        '[data-e2e="caption-input"] [contenteditable="true"]',
        '.public-DraftEditor-content[contenteditable="true"]',
        '[contenteditable="true"][role="textbox"]',
        '[contenteditable="true"]',
    ),
    "threads": (
        '[role="dialog"] [contenteditable="true"][role="textbox"]',
        '[role="dialog"] [contenteditable="true"]',
    ),
    "facebook": (
        '[role="dialog"] [contenteditable="true"][role="textbox"]',
        '[role="dialog"] [contenteditable="true"]',
    ),
}

_YOUTUBE_TITLE_SELECTORS: tuple[str, ...] = (
    '#title-textarea #textbox[contenteditable="true"]',
    'ytcp-video-title #textbox[contenteditable="true"]',
    '#textbox[contenteditable="true"][aria-label*="title" i]',
)

_YOUTUBE_UPLOAD_DIALOG_SELECTORS: tuple[str, ...] = (
    'ytcp-uploads-file-picker input[type="file"]',
    'input[type="file"][name="Filedata"]',
)


def _is_composer_url(url: str, site: str) -> bool:
    if site not in COMPOSERS:
        return False
    at = urllib.parse.urlsplit(url or "")
    target = urllib.parse.urlsplit(COMPOSERS[site])
    return at.scheme == "https" and at.hostname == target.hostname and not _auth_url(url)


def _valid_attachment(site: str, attachment: Any) -> Path | None:
    if site not in _MEDIA_SELECTORS or not isinstance(attachment, dict) or attachment.get("confirmed") is not True:
        return None
    raw_path = attachment.get("path")
    expected_sha = attachment.get("sha256")
    if not isinstance(raw_path, str) or not raw_path.strip() or not isinstance(expected_sha, str) or not expected_sha.strip():
        return None
    try:
        path = Path(raw_path)
        if (not path.is_absolute() or str(path).startswith(("\\\\", "//")) or not path.is_file()
                or path.is_symlink() or path.stat().st_size <= 0):
            return None
        ext = path.suffix.lower()
        if ext not in _MEDIA_EXTS:
            return None
        if site in ("youtube", "tiktok") and ext not in _VIDEO_EXTS:
            return None
        digest = hashlib.sha256()
        with path.open("rb") as file:
            for block in iter(lambda: file.read(1024 * 1024), b""):
                digest.update(block)
        if not hmac.compare_digest(digest.hexdigest(), expected_sha.strip().lower()):
            return None
        return path
    except OSError:
        return None


def _locator_label(loc: Any) -> str:
    try:
        return str(loc.evaluate(
            "el => ((el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) || el.innerText || el.value || '')"
        ) or "").strip()
    except Exception:
        return ""


def _safe_click_trigger(page: Any, site: str, loc: Any, *, timeout: int = 4000) -> bool:
    if not _is_composer_url(page.url, site):
        return False
    try:
        target = loc.first
        if target.count() == 0:
            return False
        label = re.sub(r"\s+", " ", _locator_label(target))[:120]
        if _NEVER_CLICK_IN_COMPOSER.match(label) or is_public_action(label):
            return False
        target.click(timeout=timeout)
        return True
    except Exception:
        return False


def _wait_unique_locator(
    page: Any,
    site: str,
    selectors: tuple[str, ...],
    *,
    state: str = "attached",
    timeout: int = 4500,
) -> Any | None:
    deadline = time.monotonic() + max(0.2, timeout / 1000.0)
    while True:
        if not _is_composer_url(page.url, site):
            return None
        for sel in selectors:
            try:
                loc = page.locator(sel)
                if loc.count() == 1:
                    if state != "visible" or loc.first.is_visible():
                        return loc
            except Exception:
                pass
        remaining_ms = int((deadline - time.monotonic()) * 1000)
        if remaining_ms <= 0:
            return None
        try:
            page.wait_for_timeout(min(150, remaining_ms))
        except Exception:
            return None


def _open_composer(page: Any, site: str) -> bool:
    if not _is_composer_url(page.url, site):
        return False
    if site == "x":
        return _wait_unique_locator(page, site, _DRAFT_SELECTORS["x"], state="visible", timeout=2500) is not None
    if site == "tiktok":
        return _wait_unique_locator(page, site, _MEDIA_SELECTORS["tiktok"], state="attached", timeout=2500) is not None
    if site == "linkedin":
        if _wait_unique_locator(page, site, _DRAFT_SELECTORS["linkedin"], state="visible", timeout=1500) is not None:
            return True
        return _safe_click_trigger(
            page, site, page.get_by_role("button", name=re.compile(r"^Start a post", re.I)), timeout=5000
        )
    if site == "instagram":
        if _wait_unique_locator(page, site, _MEDIA_SELECTORS["instagram"], state="attached", timeout=800) is not None:
            return True
        if _safe_click_trigger(page, site, page.get_by_role("link", name=re.compile(r"^(?:Create|New post)$", re.I))):
            return True
        return _safe_click_trigger(page, site, page.get_by_role("button", name=re.compile(r"^(?:Create|New post)$", re.I)))
    if site == "youtube":
        if (
            _wait_unique_locator(page, site, _YOUTUBE_UPLOAD_DIALOG_SELECTORS, state="attached", timeout=1000) is not None
            or _wait_unique_locator(page, site, _YOUTUBE_TITLE_SELECTORS, state="visible", timeout=500) is not None
        ):
            return True
        if _safe_click_trigger(page, site, page.locator("#create-icon"), timeout=5000) or _safe_click_trigger(
            page, site, page.get_by_role("button", name=re.compile(r"^Create$", re.I)), timeout=4000
        ):
            try:
                menu_item = page.get_by_text(re.compile(r"^Upload videos?$", re.I))
                menu_item.first.wait_for(state="visible", timeout=3500)
                if _safe_click_trigger(page, site, menu_item, timeout=4000):
                    return True
            except Exception:
                pass
        return _safe_click_trigger(
            page, site, page.locator("#upload-icon"), timeout=4000
        ) or _safe_click_trigger(
            page, site, page.get_by_role("button", name=re.compile(r"^Upload videos?$", re.I)), timeout=4000
        )
    if site == "threads":
        if _wait_unique_locator(page, site, _DRAFT_SELECTORS["threads"], state="visible", timeout=1000) is not None:
            return True
        pattern = re.compile(r"^(?:Create|New thread|Start a thread|What's new\?)$", re.I)
        if _safe_click_trigger(page, site, page.get_by_role("button", name=pattern)):
            return True
        return _safe_click_trigger(page, site, page.get_by_role("link", name=pattern))
    if site == "facebook":
        if _wait_unique_locator(page, site, _DRAFT_SELECTORS["facebook"], state="visible", timeout=1000) is not None:
            return True
        pattern = re.compile(r"^(?:Create post|What's on your mind)", re.I)
        return _safe_click_trigger(page, site, page.get_by_role("button", name=pattern), timeout=5000)
    return False


def _file_picker_trigger(page: Any, site: str) -> Any | None:
    if site == "linkedin":
        return page.locator('[role="dialog"]').get_by_role(
            "button", name=re.compile(r"^(?:Add media|Add a photo|Add a video|Media)$", re.I)
        )
    if site == "facebook":
        return page.locator('[role="dialog"]').get_by_role(
            "button", name=re.compile(r"^(?:Photo/video|Add photos/videos)$", re.I)
        )
    if site == "instagram":
        return page.locator('[role="dialog"]').get_by_role(
            "button", name=re.compile(r"^Select (?:from computer|files?)$", re.I)
        )
    if site == "youtube":
        return page.get_by_role("button", name=re.compile(r"^Select files?$", re.I))
    if site == "tiktok":
        return page.get_by_role("button", name=re.compile(r"^Select (?:videos?|files?)$", re.I))
    return None


def _stage_media(page, site, attachment) -> bool:
    path = _valid_attachment(site, attachment)
    if path is None or not _is_composer_url(page.url, site):
        return False
    selectors = _MEDIA_SELECTORS[site]
    box = _wait_unique_locator(page, site, selectors, state="attached", timeout=3500)
    if box is None:
        trigger = _file_picker_trigger(page, site)
        if trigger is not None:
            try:
                if trigger.first.count() > 0:
                    label = re.sub(r"\s+", " ", _locator_label(trigger.first))[:120]
                    if not _NEVER_CLICK_IN_COMPOSER.match(label) and not is_public_action(label):
                        with page.expect_file_chooser(timeout=2500) as fc_info:
                            trigger.first.click(timeout=3500)
                        if not _is_composer_url(page.url, site):
                            return False
                        fc_info.value.set_files(str(path), timeout=5500)
                        return True
            except Exception:
                pass
        box = _wait_unique_locator(page, site, selectors, state="attached", timeout=4000)
    if box is None or not _is_composer_url(page.url, site):
        return False
    try:
        box.set_input_files(str(path), timeout=5500)
        return True
    except Exception:
        return False


def _fill_unique_box(
    page: Any,
    site: str,
    selectors: tuple[str, ...],
    value: str,
    *,
    timeout: int = 8000,
    allow_replace: bool = False,
) -> bool:
    clean_value = (value or "").replace("\r\n", "\n")
    if not clean_value.strip() or not _is_composer_url(page.url, site):
        return False
    box = _wait_unique_locator(page, site, selectors, state="visible", timeout=timeout)
    if box is None or not _is_composer_url(page.url, site):
        return False
    try:
        tag = str(box.evaluate("el => (el.tagName || '').toLowerCase()") or "")
        existing = box.input_value(timeout=1500) if tag in ("input", "textarea") else box.inner_text(timeout=1500)
        if not allow_replace and existing.strip():
            return False
        # fill() does not simulate Enter, even in multi-line posts.
        box.fill(clean_value, timeout=4500)
        after = box.input_value(timeout=1500) if tag in ("input", "textarea") else box.inner_text(timeout=1500)
        return after.strip() == clean_value.strip()
    except Exception:
        return False


def _stage_youtube_title(page, title) -> bool:
    clean_title = (title or "").replace("\r\n", "\n").strip()
    if not clean_title:
        return False
    return _fill_unique_box(page, "youtube", _YOUTUBE_TITLE_SELECTORS, clean_title, timeout=8000, allow_replace=True)


def _stage_draft(page, site, text) -> bool:
    if not _is_composer_url(page.url, site) or site not in _DRAFT_SELECTORS or not (text or "").strip():
        return False
    selectors = _DRAFT_SELECTORS[site]
    if _wait_unique_locator(page, site, selectors, state="visible", timeout=1000) is None:
        _open_composer(page, site)
    return _fill_unique_box(page, site, selectors, text, timeout=8000, allow_replace=False)


# Fixed read-only dashboard pages for owner-triggered analytics snapshots.
# Agent requests are always refused; cookies/tokens/raw HTML are never returned.
ANALYTICS_PAGES: dict[str, str] = {
    "youtube": "https://studio.youtube.com/",
    "linkedin": "https://www.linkedin.com/analytics/creator/content/",
    "x": "https://x.com/i/account_analytics",
    "instagram": "https://www.instagram.com/accounts/insights/",
    "tiktok": "https://www.tiktok.com/tiktokstudio/analytics",
    "facebook": "https://www.facebook.com/professional_dashboard/insights/",
    "threads": "https://www.threads.com/insights",
}

_EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
_SECRET_RE = re.compile(
    r"(?:Bearer\s+[A-Za-z0-9._~+/=-]{8,}|sk[_-][A-Za-z0-9_-]{12,}|AIza[\w-]{16,}|gh[pousr]_[\w-]{20,})",
    re.IGNORECASE,
)


# Dashboard text often separates metric name and value across DOM nodes.
# Never use a menu, an upsell or a feed as evidence about an account.
_METRIC_LABEL = re.compile(
    r"^(?:(?:total|current|new|net|average|avg\.?|unique|returning|post|video|channel|content|profile|estimated|top|your|monthly|weekly|daily|organic|engaged) )*"
    r"(?:views?|subscribers?|impressions?|followers?|following|engagements?|interactions?|accounts? reached|reach|"
    r"accounts? engaged|members? reached|watch time|view duration|viewer retention|viewers?|profile visits?|profile appearances?|"
    r"reactions?|likes?|comments?|reposts?|shares?|clicks?|saves?|bookmarks?|click.through rate|engagement rate|revenue|"
    r"search appearances?|profile viewers?|link clicks?|watch hours|audience|posts?|videos? published)"
    r"(?:\s*\((?:hours|minutes|seconds|days|%)\))?$", re.I)
_MEASURE = re.compile(r"^[+\-−]?[$€£₹]?\s*\d[\d,.: ]*(?:[kmb]|%|hours?|minutes?|seconds?|hrs?|mins?|s)?$", re.I)
_PERIOD = re.compile(r"^(?:in (?:the )?)?(?:last|past|previous) \d+ (?:days?|hours?|weeks?|months?)$", re.I)


def dashboard_figures(raw: str) -> list[str]:
    parts = [re.sub(r"\s+", " ", s).strip(" :") for s in raw.splitlines() if s.strip()]
    found = []
    for i, part in enumerate(parts):
        if len(part) > 90:
            continue
        pairs = [(part, parts[i+1] if i+1 < len(parts) else "")]
        if i and (i == 1 or not _METRIC_LABEL.fullmatch(parts[i-2])):
            pairs.append((part, parts[i-1]))
        for m in re.finditer(" ", part):
            a,b = part[:m.start()].rstrip(":"),part[m.end():]
            pairs.extend(((a,b),(b,a)))
        for label, value in pairs:
            if _METRIC_LABEL.fullmatch(label) and _MEASURE.fullmatch(value):
                item = f"{label}: {value}"
                if item not in found:
                    found.append(item)
                break
    return found[:18]


def _dashboard_url(site, url):
    target = urllib.parse.urlsplit(ANALYTICS_PAGES[site])
    at = urllib.parse.urlsplit(url)
    if at.scheme != "https" or at.hostname != target.hostname or _auth_url(url):
        return False
    if site == "youtube":
        return bool(re.fullmatch(r"/(?:channel/[\w-]+(?:/analytics(?:/[\w-]+)*)?/?)?", at.path))
    return at.path.rstrip("/") == target.path.rstrip("/") or (
        site == "linkedin" and at.path.startswith("/analytics/creator/"))


def _clean_analytics_lines(raw_text: str, *, max_lines: int = 24, max_chars: int = 1600) -> list[str]:
    lines: list[str] = []
    seen: set[str] = set()
    used = 0
    for raw in (raw_text or "").splitlines():
        line = re.sub(r"\s+", " ", raw).strip()
        if len(line) < 2 or len(line) > 180:
            continue
        line = _SECRET_RE.sub("[redacted]", _EMAIL_RE.sub("[email]", line))
        low = line.lower()
        if low in seen:
            continue
        if any(skip in low for skip in ("cookie", "password", "passkey", "two-factor", "sign in", "log in")):
            continue
        seen.add(low)
        lines.append(line)
        used += len(line)
        if len(lines) >= max_lines or used >= max_chars:
            break
    return lines


# Sign-in windows the creator has open, by the folder that keeps the sign-ins.
# They are ordinary browser windows: nothing in this app can see or drive them.
_SIGN_IN_WINDOWS: dict[str, Any] = {}
_SIGN_IN_LOCK = threading.Lock()

_USER_AGENTS: dict[str, str | None] = {}


def find_chromium_exe(*, require_gui: bool = False) -> str | None:
    roots = [Path(os.environ.get("LOCALAPPDATA", "")) / "ms-playwright"]
    if os.name != "nt":
        # Development and test machines only: the app ships for Windows.
        roots = [Path.home() / ".cache" / "ms-playwright"]
    if os.environ.get("PLAYWRIGHT_BROWSERS_PATH"):
        roots.insert(0, Path(os.environ["PLAYWRIGHT_BROWSERS_PATH"]))
    for pw in roots:
        if not pw.is_dir():
            continue
        full = "chromium-*/chrome-win64/chrome.exe" if os.name == "nt" else "chromium-*/chrome-linux*/chrome"
        shell = ("chromium_headless_shell-*/chrome-headless-shell-win64/chrome-headless-shell.exe" if os.name == "nt"
                 else "chromium_headless_shell-*/chrome-headless-shell-linux*/chrome-headless-shell")
        patterns = (full,) if require_gui else (full, shell)
        for pattern in patterns:
            hits = sorted(pw.glob(pattern), reverse=True)
            if hits:
                return str(hits[0])
    for candidate in (
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    ):
        if Path(candidate).is_file():
            return candidate
    return None


JS_SNAPSHOT_SCRIPT = r"""(maxEls) => {
  for (const old of document.querySelectorAll('[data-ca-ref]')) {
    old.removeAttribute('data-ca-ref');
  }
  const selector = [
    'a[href]',
    'button',
    'input:not([type="hidden"])',
    'textarea',
    'select',
    '[role="button"]',
    '[role="link"]',
    '[role="textbox"]',
    '[role="searchbox"]',
    '[role="tab"]',
    '[role="checkbox"]',
    '[role="radio"]',
    '[role="combobox"]',
    '[role="menuitem"]',
    '[contenteditable="true"]'
  ].join(',');

  // A ref names one control in this snapshot only.
  document.querySelectorAll('[data-ca-ref]').forEach(el => el.removeAttribute('data-ca-ref'));
  const nodes = Array.from(document.querySelectorAll(selector));
  const elements = [];
  let idx = 1;

  for (const el of nodes) {
    if (elements.length >= maxEls) break;
    const rect = el.getBoundingClientRect();
    if (!rect || rect.width < 2 || rect.height < 2) continue;
    if (rect.bottom < 0 || rect.top > window.innerHeight + 600) continue;
    const style = window.getComputedStyle(el);
    if (style.visibility === 'hidden' || style.display === 'none' || Number(style.opacity) === 0) {
      continue;
    }
    const ref = 'e' + idx++;
    el.setAttribute('data-ca-ref', ref);
    const tag = (el.tagName || '').toLowerCase();
    const role = (el.getAttribute('role') || (tag === 'a' ? 'link' : tag === 'input' ? (el.type || 'textbox') : tag)).toLowerCase();
    const rawName = (
      el.getAttribute('aria-label') ||
      el.innerText ||
      el.getAttribute('title') ||
      el.getAttribute('alt') ||
      el.getAttribute('placeholder') ||
      ''
    ).replace(/\s+/g, ' ').trim();
    const entry = {
      ref,
      role,
      tag,
      name: rawName.slice(0, 120),
    };
    if (tag === 'input' || tag === 'textarea' || tag === 'select') {
      const ac = String(el.autocomplete || '');
      const guarded = el.type === 'password' || ac === 'one-time-code' || /^(cc-|username|current-password|new-password)/.test(ac) ||
        (el.form && el.form.querySelector('input[type="password"]') && tag === 'input');
      if (guarded) {
        entry.value = el.value ? '••••' : '';
      } else if (typeof el.value === 'string' && el.value) {
        entry.value = el.value.slice(0, 80);
      }
      if (el.placeholder) entry.placeholder = String(el.placeholder).slice(0, 80);
      if (el.type === 'checkbox' || el.type === 'radio') entry.checked = !!el.checked;
    }
    if (tag === 'a' && el.href) {
      entry.href = String(el.href).slice(0, 220);
    }
    if (el.disabled || el.getAttribute('aria-disabled') === 'true') {
      entry.disabled = true;
    }
    elements.push(entry);
  }

  const bodyText = (document.body ? (document.body.innerText || '') : '')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 6000);

  const isVisible = el => {
    if (!el) return false;
    const style = window.getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden' || Number(style.opacity) === 0) return false;
    const r = el.getBoundingClientRect();
    return r.width > 1 && r.height > 1;
  };
  const titleText = String(document.title || '');
  const hasPassword = Array.from(document.querySelectorAll('input[type="password"]')).some(isVisible);
  const challengeRe = /verify you are human|are you a robot|checking your browser|just a moment\.\.\.|attention required|complete the security check|prove you are human|two-factor authentication|2-step verification|enter (?:your |the )?(?:verification|security) code|security check|captcha/i;
  const hasAppShell = !!document.querySelector('[role="feed"], article, [contenteditable="true"]');
  const visibleHeadingMatch = !hasAppShell && Array.from(document.querySelectorAll('h1, h2'))
    .filter(isVisible)
    .some(h => challengeRe.test((h.innerText || '').trim().slice(0, 120)));
  const hasCaptcha =
    Array.from(document.querySelectorAll(
      'iframe[src*="recaptcha"]:not([src*="size=invisible"]), iframe[src*="hcaptcha"], iframe[src*="turnstile"], .g-recaptcha, .h-captcha, .cf-turnstile'
    )).some(el => !el.closest('.grecaptcha-badge') && isVisible(el)) ||
    challengeRe.test(titleText) ||
    visibleHeadingMatch ||
    (!hasAppShell && bodyText.length < 900 && challengeRe.test(bodyText));

  let blockerReason = '';
  if (hasCaptcha) {
    blockerReason = 'Human verification or CAPTCHA detected — click Pop out window to complete it yourself.';
  } else if (hasPassword && /sign in|log in|login|password|authenticate/i.test(titleText + ' ' + bodyText.slice(0, 1200))) {
    blockerReason = 'Sign-in page detected — press Sign in to log in yourself.';
  }

  return {
    title: String(document.title || '').slice(0, 200),
    url: String(location.href || ''),
    elements,
    text: bodyText,
    needsUser: blockerReason.length > 0,
    blockerReason,
    scrollY: Math.round(window.scrollY || 0),
    scrollHeight: Math.round(document.documentElement ? document.documentElement.scrollHeight : 0),
    innerHeight: Math.round(window.innerHeight || 0),
  };
}"""


def _format_elements_text(elements: list[dict[str, Any]]) -> str:
    lines: list[str] = []
    for el in elements:
        parts = [f"[{el['ref']}]", el.get("role", el.get("tag", "el"))]
        name = (el.get("name") or "").strip()
        if name:
            parts.append(f'"{name}"')
        if el.get("value"):
            parts.append(f'value="{el["value"]}"')
        if el.get("checked") is True:
            parts.append("[checked]")
        if el.get("disabled") is True:
            parts.append("[disabled]")
        if el.get("href"):
            parts.append(f'-> {el["href"][:90]}')
        lines.append(" ".join(parts))
    return "\n".join(lines)


PUBLIC_ACTION = re.compile(
    r"^\s*(post( all| now)?|re-?post|tweet|publish( now| video)?|schedule( post)?|reply|comment|send( now| message| invite| invitation)?|"
    r"like|follow|connect|subscribe|delete( .*)?|remove account|buy( now)?|pay( .*)?|place order|purchase|checkout|"
    r"confirm (order|purchase|payment)|start subscription)\s*$", re.I)
HELD = ("This would post, message, delete or pay from the creator's own browser. "
        "Agents cannot do that here. Prepare a private draft and let the creator do it.")


AMBIGUOUS = ("This control is on a site the creator is signed in to and it cannot be confirmed as read-only. "
             "Agents stop here. The creator can press it in the browser.")
SUBMITS = ("This would send a form from the browser. Agents cannot submit forms that change something. "
           "Prepare a private draft and let the creator send it.")
CREDENTIAL = "Agents never type into password, one-time code or card fields. The creator signs in or pays personally."
UPLOAD = "Agents cannot upload files from the browser. The creator chooses and uploads files personally."
EFFECT_ADDRESS = ("This address would change something on a site the creator is signed in to, such as signing out, "
                  "deleting, confirming or paying. Agents cannot open it.")
STALE = ("The page, tab, account or control changed since the last snapshot, or the creator took control. "
         "Take a new snapshot before acting.")
TAKEOVER = "The creator took control of this browser. The action was not run."

# Path parts and query keys that act when merely opened. A second layer only:
# the structure of the control and the request method decide first.
_EFFECT_PART = re.compile(
    r"^(log-?out|sign-?out|delete|remove|destroy|unsubscribe|deactivate|confirm|authori[sz]e|oauth2?|checkout|pay|"
    r"purchase|buy|intent|revoke|follow|unfollow|subscribe|vote|block|accept)$", re.I)
_EFFECT_KEY = re.compile(r"^(action|do|op|cmd|confirm|delete|remove)$", re.I)
# Cookie and storage names that carry a sign-in. Values are only ever hashed in memory.
_AUTH_NAME = re.compile(r"sess|auth|token|sid|login|user|account|jwt|li_at|secure", re.I)
_SALT = os.urandom(16)


def effectful_url(url: str) -> bool:
    """True when opening the address itself is likely to act, not only read."""
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return True
    if any(_EFFECT_PART.match(seg) for seg in parts.path.split("/") if seg):
        return True
    return any(_EFFECT_KEY.match(k) for k, _ in urllib.parse.parse_qsl(parts.query, keep_blank_values=True))


def carries_address(url: str) -> bool:
    """True when an address names another address to send the browser on to."""
    try:
        values = urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query, keep_blank_values=True)
    except ValueError:
        return True
    return any(v.strip().lower().startswith(("/", "http:", "https:")) for _, v in values)


class _Stop(Exception):
    """An agent action that must not run, or whose effect was stopped."""

    def __init__(self, error: str, **extra: Any) -> None:
        super().__init__(error)
        self.payload = {"ok": False, "error": error, **extra}


def _host(url: str) -> str:
    try:
        return (urllib.parse.urlsplit(url).hostname or "").lower()
    except ValueError:
        return ""


def _on(hosts, url: str) -> bool:
    host = _host(url)
    return bool(host) and any(host == h or host.endswith("." + h) for h in hosts)


JS_SIGNATURES = r"""() => Object.fromEntries([...document.querySelectorAll('[data-ca-ref]')].map(e => [
  e.getAttribute('data-ca-ref'),
  [e.tagName, e.getAttribute('type') || '', e.getAttribute('aria-label') || '', (e.innerText || '').trim().slice(0, 80),
   e.getAttribute('href') || '', e.getAttribute('formaction') || '', (e.form && e.form.getAttribute('action')) || ''].join('|')]))"""
OWNER_CONTROL = ("prepare_post", "set_paused", "takeover", "release_control", "pop_out", "sign_in", "dock", "reset_profile", "stop")
OWNER_INPUT = ("click", "type", "press", "select", "scroll", "open", "new_tab", "switch_tab", "close_tab", "back", "forward", "reload")
_STORAGE_FIELDS = ("storageKind", "storageKey", "storagePath", "connectionId", "provider",
                   "expectedChannelId", "revocationGeneration", "lockId", "tabGroupWorkspaceId",
                   "tabGroupRole", "persistSession", "allowCredentialEntry")
_PRODUCTION_PATH = re.compile(
    r"/(?:google/chrome/user data|microsoft/edge/user data|bravesoftware/brave-browser/user data|"
    r"chromium/user data|mozilla/firefox/profiles|opera software/opera|application support/google/chrome|"
    r"application support/microsoft edge|\.config/(?:google-chrome|chromium)|\.mozilla/firefox)(?:/|$)", re.I)


def _wire_storage(data_dir, req):
    kind, key, raw = (req.get(field) for field in ("storageKind", "storageKey", "storagePath"))
    if not isinstance(key, str) or not re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", key) or not isinstance(raw, str):
        raise ValueError("Invalid browser storage spec.")
    parts = raw.replace("\\", "/").split("/")
    workspace, role = req["projectId"], req["role"]
    if kind == "legacyShared" and parts == ["shared-browser", "site-data"]:
        identity = ("@shared", "@shared")
    elif kind == "legacyWorkspaceRole" and list(map(os.path.normcase, parts)) == ["browser-profiles", workspace, role]:
        identity = (workspace, role)
    elif (kind == "connectionDedicated" and len(parts) == 3 and parts[0] == "account-profiles"
          and re.fullmatch(r"[0-9a-f]{16}", parts[1]) and parts[2] == key
          and isinstance(req.get("connectionId"), str) and req["connectionId"].strip()):
        identity = ("@account", os.path.normcase("/".join(parts[1:])))
    else:
        raise ValueError("Invalid browser storage path.")
    root = data_dir.resolve()
    target = root.joinpath(*parts)
    if target.resolve() != target or _PRODUCTION_PATH.search(target.as_posix()):
        raise ValueError("Unsafe browser storage path.")
    return identity
_AUTH_PATH = re.compile(r"/(?:oauth2?|callback|signin|sign-in|login|log-in|challenge|verify|mfa|2fa|magic-link|reset-password)(?:/|$)", re.I)
_PRIVATE_QUERY = re.compile(r"token|secret|password|credential|signature|^(code|state|auth|key|session|sig|otp|ticket|samlresponse)$", re.I)
_TRACKING_QUERY = re.compile(r"^(utm_.*|fbclid|gclid)$", re.I)
_AUTH_DOM = r"""() => {
  const isVisible = el => {
    if (!el) return false;
    const style = window.getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden' || Number(style.opacity) === 0) return false;
    const r = el.getBoundingClientRect();
    return r.width > 1 && r.height > 1;
  };
  if (Array.from(document.querySelectorAll('input[type="password"], input[autocomplete="one-time-code"]')).some(isVisible)) {
    return true;
  }
  if (Array.from(document.querySelectorAll(
    'iframe[src*="recaptcha"]:not([src*="size=invisible"]), iframe[src*="hcaptcha"], ' +
    'iframe[src*="turnstile"], .g-recaptcha, .h-captcha, .cf-turnstile'
  )).some(el => !el.closest('.grecaptcha-badge') && isVisible(el))) {
    return true;
  }
  const challengeRe = /verify you are human|are you a robot|checking your browser|just a moment\.\.\.|attention required|complete the security check|prove you are human|two-factor authentication|2-step verification|enter (?:your |the )?(?:verification|security) code|security check|captcha/i;
  if (challengeRe.test(String(document.title || ''))) return true;
  const hasAppShell = !!document.querySelector('[role="feed"], article, [contenteditable="true"]');
  if (hasAppShell) return false;
  if (Array.from(document.querySelectorAll('h1, h2')).filter(isVisible)
      .some(h => challengeRe.test((h.innerText || '').trim().slice(0, 120)))) {
    return true;
  }
  const bodyText = (document.body?.innerText || '').replace(/\s+/g, ' ').trim();
  return bodyText.length < 900 && challengeRe.test(bodyText);
}"""


# What a control is, read from its structure so the language of its label does not matter.
JS_CONTROL = r"""e => {
  let b = e.closest('a,button,[role=button],[role=link],[role=tab],[role=menuitem],input,select,textarea,summary,label,[contenteditable=""],[contenteditable=true]') || e;
  if (b.tagName === 'LABEL' && b.control) b = b.control;
  const tag = b.tagName.toLowerCase();
  const type = (b.getAttribute('type') || '').toLowerCase();
  const form = b.form || b.closest('form');
  const ac = String(b.autocomplete || '');
  const label = t => t.getAttribute('aria-label') || t.innerText || t.value || '';
  const out = {
    tag, type, role: (b.getAttribute('role') || '').toLowerCase(), label: label(b),
    href: tag === 'a' ? String(b.href || '') : '', rawHref: tag === 'a' ? (b.getAttribute('href') || '') : '',
    file: tag === 'input' && type === 'file',
    credential: tag === 'input' && (type === 'password' || ac === 'one-time-code' || /^(cc-|current-password|new-password)/.test(ac)),
    editable: tag === 'textarea' || b.isContentEditable || (tag === 'input' && !['checkbox','radio','submit','button','image','reset','file','range','color'].includes(type)),
    multiline: tag === 'textarea' || b.isContentEditable,
    toggle: tag === 'select' || (tag === 'input' && (type === 'checkbox' || type === 'radio')),
    disclosure: tag === 'summary' || b.hasAttribute('aria-expanded') || b.hasAttribute('aria-haspopup') || b.getAttribute('role') === 'tab',
    submits: !!form && ((tag === 'button' && (type === '' || type === 'submit')) || (tag === 'input' && (type === 'submit' || type === 'image'))),
    form: null,
  };
  if (form) out.form = {
    method: String((out.submits && b.getAttribute('formmethod')) || form.getAttribute('method') || 'get').toLowerCase(),
    action: String((out.submits && b.formAction) || form.action || location.href),
    guarded: !!form.querySelector('input[type=password],input[type=file]'),
    labels: [...form.querySelectorAll('button,input[type=submit]')].map(label),
  };
  return out;
}"""


def is_public_action(label: str) -> bool:
    """True for a control that acts on the outside world. Reading and searching are not."""
    return bool(PUBLIC_ACTION.match(re.sub(r"\s+", " ", label or "")[:120]))


def clean_url(url: str) -> str:
    try:
        parts = urllib.parse.urlsplit(url)
        if parts.scheme not in ("http", "https") or not parts.hostname or parts.username is not None:
            return ""
        query = "&".join(field for field in parts.query.split("&") if field and not
                         (_PRIVATE_QUERY.search(key := urllib.parse.unquote_plus(field.partition("=")[0]))
                          or _TRACKING_QUERY.search(key)))
        return parts._replace(query=query, fragment="").geturl()
    except ValueError:
        return ""


def _auth_url(url: str) -> bool:
    try:
        parts = urllib.parse.urlsplit(url)
        return bool(_AUTH_PATH.search(parts.path) or parts.username is not None or
                    any(_PRIVATE_QUERY.search(k) for field in (parts.query, parts.fragment)
                        for k, _ in urllib.parse.parse_qsl(field, keep_blank_values=True)))
    except ValueError:
        return True


def resumable_url(url: str) -> str:
    """Skip credentials, fragments and common single-use login links."""
    try:
        parts = urllib.parse.urlsplit(url)
        if parts.scheme not in ("http", "https") or not parts.hostname or parts.username is not None:
            return ""
        if re.search(r"/(?:oauth2?|callback|magic-link|reset-password)(?:/|$)", parts.path, re.I):
            return ""
        if any(_PRIVATE_QUERY.search(key) for key, _ in urllib.parse.parse_qsl(parts.query, keep_blank_values=True)):
            return ""
        return parts._replace(fragment="").geturl()
    except ValueError:
        return ""


def saved_tabs(profile: Path) -> tuple[list[str], int]:
    try:
        meta = json.loads((profile / "ca_tabs.json").read_text(encoding="utf-8"))
        tabs = meta["tabs"]
        if not isinstance(tabs, list):
            return [], 0
        urls = [u for raw in tabs if isinstance(raw, str) and (u := resumable_url(raw))]
        active = max(0, min(int(meta.get("activeIndex", 0)), len(urls) - 1))
        start = max(0, active - 3)
        return urls[start:start + 4], active - start
    except (OSError, ValueError, KeyError, TypeError, OverflowError):
        return [], 0


def wait_for_content(page: Any) -> None:
    # Analytics requests can continue long after a page becomes usable.
    try:
        page.wait_for_function(
            """() => !!document.body && (document.body.innerText.trim().length > 0 ||
               !!document.querySelector('input,button,video,canvas,[contenteditable=true]'))""",
            timeout=1200, polling=80)
    except Exception:
        pass


class _ProfileSession:
    def __init__(
        self,
        key: str,
        project_id: str,
        role: str,
        profile_dir: Path,
        context: Any,
        *,
        visible: bool,
    ) -> None:
        self.key = key
        self.project_id = project_id
        self.role = role
        self.profile_dir = profile_dir
        self.context = context
        self._owned = []
        self.closed = False
        self._checkpoint = None
        self._mark_closed = lambda *_: setattr(self, "closed", True)
        context.on("close", self._mark_closed)
        self.visible = visible
        self.active_index = 0
        self.last_used = time.monotonic()
        self.last_action = "Browser started"
        self.last_action_at = time.time()
        self.console_errors: list[str] = []
        self.needs_user = False
        self.blocker_reason = ""
        self.last_png_path: str | None = None
        self.last_png_at: float | None = None
        # Refs handed out by a snapshot stop working when this moves on.
        self.epoch = 0
        self._tab_ids = {}
        self._revisions = {}
        # Owner requests use real tabs. Never repurpose an unrelated user tab.
        self.dashboard_tabs = {}
        self.refs: tuple | None = None
        self.sigs: dict[str, str] = {}
        # Set while an agent drives these tabs: what the pages may not send.
        self.gate: dict | None = None

    def pages(self) -> list[Any]:
        active = self._owned[self.active_index] if 0 <= self.active_index < len(self._owned) else None
        self._owned = [p for p in self._owned if not p.is_closed()]
        for pg in tuple(self._tab_ids):
            if pg not in self._owned:
                del self._tab_ids[pg]
                del self._revisions[pg]
        if active in self._owned:
            self.active_index = self._owned.index(active)
        return self._owned

    def claim(self, pg, *, activate=True):
        if pg not in self._owned:
            self._owned.append(pg)
            self._tab_ids[pg] = uuid.uuid4().hex
            self._attach_listeners(pg)
            pg.on("framenavigated", lambda frame, pg=pg: frame == pg.main_frame and self._navigated(pg))
            pg.on("popup", lambda popup: self.claim(popup))
            if not self.visible:
                # Nothing is ever attached, so a page cannot get a file from an agent.
                pg.on("filechooser", lambda _chooser: self.gate is not None and self.gate["blocked"].append(UPLOAD))
            self._moved(pg)
        if activate:
            self.activate(pg)
        return pg

    def _moved(self, pg):
        self.epoch += 1
        self._revisions[pg] = next(_PAGE_GENERATIONS)

    def _navigated(self, pg):
        self.console_errors.clear()
        self._moved(pg)

    def activate(self, pg):
        self.console_errors.clear()
        self.active_index = self._owned.index(pg)
        self._moved(pg)

    def invalidate(self):
        self.refs = None
        for pg in self.pages():
            self._moved(pg)

    def revision(self, pg):
        generation = self._revisions[pg]
        return {"tab_id": self._tab_ids[pg], "page_generation": generation, "tab_revision": generation}

    def new_page(self):
        return self.claim(self.context.new_page(), activate=False)

    def active_page(self) -> Any:
        pgs = self.pages()
        if not pgs:
            pg = self.new_page()
            self.active_index = 0
            return pg
        if self.active_index >= len(pgs) or self.active_index < 0:
            self.active_index = len(pgs) - 1
        return pgs[self.active_index]

    def _attach_listeners(self, pg: Any) -> None:
        def on_console(msg: Any) -> None:
            try:
                if msg.type == "error" and self._owned[self.active_index:self.active_index + 1] == [pg]:
                    self.console_errors.append(str(msg.text)[:240])
                    if len(self.console_errors) > MAX_CONSOLE_ERRORS:
                        del self.console_errors[:-MAX_CONSOLE_ERRORS]
            except Exception:
                pass

        def on_pageerror(err: Any) -> None:
            try:
                if self._owned[self.active_index:self.active_index + 1] != [pg]:
                    return
                self.console_errors.append(str(err)[:240])
                if len(self.console_errors) > MAX_CONSOLE_ERRORS:
                    del self.console_errors[:-MAX_CONSOLE_ERRORS]
            except Exception:
                pass

        pg.on("console", on_console)
        pg.on("pageerror", on_pageerror)

    def save_tabs_meta(self) -> None:
        if self.closed:
            return
        urls = []
        active = 0
        pages = self.pages()
        if not pages:
            return
        for i, page in enumerate(pages):
            url = resumable_url(page.url)
            if url:
                if i == self.active_index:
                    active = len(urls)
                urls.append(url)
        if not urls and any(p.url != "about:blank" for p in pages):
            return
        start = max(0, active - 3)
        checkpoint = (urls[start:start + 4], active - start)
        if checkpoint == self._checkpoint:
            return
        try:
            meta = {"tabs": checkpoint[0], "activeIndex": checkpoint[1], "savedAt": time.time()}
            tmp = self.profile_dir / "ca_tabs.tmp"
            tmp.write_text(json.dumps(meta), encoding="utf-8")
            tmp.replace(self.profile_dir / "ca_tabs.json")
            self._checkpoint = checkpoint
        except OSError:
            pass

    def close(self, *, tabs_only=False) -> None:
        self.save_tabs_meta()
        if tabs_only:
            self.context.remove_listener("close", self._mark_closed)
            for pg in list(self.pages()):
                try:
                    pg.close()
                except Exception:
                    pass
            self.closed = True
            return
        try:
            self.context.close()
        except Exception:
            pass


class BrowserManager:
    """Schedule independent profiles concurrently without crossing Playwright threads."""

    def __init__(self, data_dir: Path, *, max_active: int = DEFAULT_MAX_ACTIVE,
                 idle_sec: int = DEFAULT_IDLE_SEC) -> None:
        self.data_dir = data_dir.resolve()
        self.max_active = max(1, max_active)
        self.idle_sec = max(1, idle_sec)
        self._workers: dict[tuple[str, str], _ProfileWorker] = {}
        self._changed = threading.Condition()
        self._stop = threading.Event()
        self._draining = False
        self._cancelled_requests = {}

    def start(self) -> None:
        threading.Thread(target=self._sweep, name="browser-idle", daemon=True).start()

    def _sweep(self) -> None:
        while not self._stop.wait(0.12):
            with self._changed:
                for worker in list(self._workers.values()):
                    if worker.closing or worker.pending:
                        continue
                    if any(s.visible for s in worker._sessions.values()):
                        # Sync Playwright services routed requests only during API calls.
                        worker.pending += 1
                        worker.executor.submit(worker.pump).add_done_callback(
                            lambda done, w=worker: self._completed(w, done))
                    elif worker.evictable and time.monotonic() - worker.last_used >= self.idle_sec:
                        self._retire(worker)

    def _retire(self, worker: _ProfileWorker) -> None:
        # Keep ownership until Chromium releases the profile directory.
        if worker.closing:
            return
        worker.closing = True
        def finished(_future):
            with self._changed:
                self._workers.pop(worker.identity)
                self._changed.notify_all()
        worker.executor.submit(worker._close_all).add_done_callback(finished)
        worker.executor.shutdown(wait=False)

    def _completed(self, worker: _ProfileWorker, future) -> None:
        with self._changed:
            worker.requests.pop(future, None)
            worker.automation.discard(future)
            worker.pending -= 1
            if not future.cancelled():
                worker.last_used = time.monotonic()
            if not worker.pending and not worker._sessions:
                self._retire(worker)
            self._changed.notify_all()

    def _counts(self):
        return {"awakeCount": sum(bool(w._sessions) for w in self._workers.values()),
                "maxActive": self.max_active}

    def dispatch(self, req: dict[str, Any], timeout: float = 55.0) -> dict[str, Any]:
        action = str(req.get("action", "")).strip().lower()
        deadline = time.monotonic() + timeout
        automated = bool(req.get("fromAgent")) or req.get("actor", "owner") != "owner"
        req = {**req, "fromAgent": automated}
        if automated and action in (*OWNER_CONTROL, "sleep", "sleep_all"):
            return {"ok": False, "error": "Only the creator can control browser sessions."}
        if action == "health":
            with self._changed:
                return {"ok": True, **self._counts(),
                        "chromiumExe": find_chromium_exe(require_gui=True) or find_chromium_exe()}
        if action == "sleep_all":
            if req.get("fromAgent"):
                return {"ok": False, "error": "Only the creator can sleep all profiles."}
            return self._drain(deadline)
        project = str(req.get("projectId") or "home").strip()
        role = str(req.get("role") or "creator-manager").strip()
        if not all(re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", item) and item == _safe_segment(item)
                   for item in (project, role)):
            return {"ok": False, "error": "Invalid browser profile identity."}
        identity = (os.path.normcase(project), os.path.normcase(role))
        req = {**req, "projectId": identity[0], "role": identity[1]}
        anonymous = (automated or req.get("anonymous") is True or req.get("isolated") is True
                     or req.get("storageKind") == "anonymousEphemeral"
                     or role.lower() == "researcher"
                     or str(req.get("actor_role", "")).strip().lower() == "researcher")
        if anonymous:
            req = {**req, "anonymous": True, "isolated": True, "shared": False}
            for field in (*_STORAGE_FIELDS, "profile", "profile_key", "profileKey", "storage_dir", "project_id"):
                req.pop(field, None)
            identity = ("@anonymous/" + identity[0], identity[1])
        elif any(field in req for field in ("storageKind", "storagePath", "storageKey")):
            for target, source in (("projectId", "tabGroupWorkspaceId"), ("role", "tabGroupRole")):
                if source in req:
                    value = req[source]
                    if not isinstance(value, str) or value != _safe_segment(value):
                        return {"ok": False, "error": "Invalid browser tab group."}
                    req[target] = os.path.normcase(value)
            project, role = req["projectId"], req["role"]
            try:
                identity = _wire_storage(self.data_dir, req)
            except (ValueError, OSError, RuntimeError):
                return {"ok": False, "error": "Invalid browser storage spec or path."}
        elif req.get("profile_key") is not None:
            profile = req["profile_key"]
            if not isinstance(profile, str) or not re.fullmatch(r"[a-zA-Z0-9_-]{1,128}", profile):
                return {"ok": False, "error": "Invalid browser connection profile."}
            identity = ("@connection", os.path.normcase(profile))
        elif req.get("shared") is True:
            # A single persistent Chromium context owns account storage.
            # Project/role identifies only its tab group, never a cookie export.
            identity = ("@shared", "@shared")
        with self._changed:
            worker = self._workers.get(identity)
            request_id = req.get("request_id")
            cancellation_key = (identity, req["projectId"], req["role"], automated, request_id)
            tracked = isinstance(request_id, str) and len(request_id) == 64
            if tracked:
                now = time.monotonic()
                self._cancelled_requests = {k: expires for k, expires in self._cancelled_requests.items()
                                            if expires > now}
            if action == "cancel_request":
                if tracked and (worker is None or not worker.cancel_request(req)):
                    if len(self._cancelled_requests) >= 256:
                        del self._cancelled_requests[next(iter(self._cancelled_requests))]
                    self._cancelled_requests[cancellation_key] = now + 60
                return {"ok": True}
            took_public_control = False
            if not automated and not anonymous:
                public = self._workers.get(("@anonymous/" + req["projectId"], req["role"]))
                public_reason = None
                if action in ("takeover", "sign_in", "pop_out") or (action == "set_paused" and req.get("paused")):
                    public_reason = "sign_in" if action == "sign_in" else "takeover"
                if public is not None and not public.closing:
                    if public_reason:
                        public.interrupt(req, public_reason)
                    elif action in OWNER_INPUT and public.automation:
                        public.interrupt(req, "takeover")
                        took_public_control = True
                    elif action == "stop":
                        public.interrupt(req)
                elif public_reason:
                    path = _ProfileWorker.public_pause_file(self.data_dir, req["projectId"], req["role"])
                    _ProfileWorker.write_pause(path, public_reason)
            while True:
                if tracked and cancellation_key in self._cancelled_requests:
                    return {"ok": False, "cancelled": True, "error": "Browser request cancelled."}
                if self._stop.is_set() or self._draining:
                    return {"ok": False, "error": "Browser service is stopping."}
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return {"ok": False, "error": "Browser busy. Action did not start."}
                worker = self._workers.get(identity)
                if worker is not None:
                    if not worker.closing:
                        break
                elif action in ("status", "tabs", "sleep", "stop") or req.get("onlyIfAwake"):
                    # A passive inspection must never wake or evict a profile.
                    reader = _ProfileWorker(self.data_dir, identity)
                    try:
                        key = _profile_key(req["projectId"], req["role"])
                        passive = action if action == "release_control" else "status"
                        return {**reader._observation(req, key, reader._handle({**req, "action": passive})), **self._counts()}
                    finally:
                        reader._close_all()
                        reader.executor.shutdown(wait=False)
                elif len(self._workers) < self.max_active:
                    worker = _ProfileWorker(self.data_dir, identity)
                    self._workers[identity] = worker
                    break
                elif not any(w.closing for w in self._workers.values()):
                    idle = [w for w in self._workers.values() if w.evictable]
                    if idle:
                        self._retire(min(idle, key=lambda w: w.last_used))
                        continue
                    elif all(not w.pending for w in self._workers.values()):
                        return {"ok": False, "error": "All browsers are in use. Dock a window first."}
                self._changed.wait(remaining)

            if automated:
                req["_control"] = worker.control
            if automated or tracked:
                req["_cancelled"] = threading.Event()
            worker.pending += 1
            if not automated and (action in OWNER_CONTROL or action in OWNER_INPUT):
                reason = None
                if action == "sign_in":
                    reason = "sign_in"
                elif action == "prepare_post":
                    reason = "composer"
                elif action in ("takeover", "pop_out") or (action == "set_paused" and req.get("paused")) or (
                        action in OWNER_INPUT and (worker.automation or took_public_control)):
                    reason = "takeover"
                worker.interrupt(req, reason)
            future = worker.executor.submit(worker.execute, req, deadline)
            if automated or tracked:
                worker.requests[future] = req
            if automated:
                worker.automation.add(future)
            future.add_done_callback(lambda done: self._completed(worker, done))
        try:
            result = future.result(timeout=max(0, deadline - time.monotonic()))
        except concurrent.futures.CancelledError:
            if req.get("_cancelled") and req["_cancelled"].is_set():
                result = {"ok": False, "error": "Browser request cancelled.", "cancelled": True}
            else:
                result = {"ok": False, "error": TAKEOVER, "staleSnapshot": True}
        except concurrent.futures.TimeoutError:
            if future.cancel():
                return {"ok": False, "error": "Queue timed out. Action did not start."}
            if req.get("_cancelled"):
                req["_cancelled"].set()
            return {"ok": False, "error": "Browser timed out. Check the page before retrying.",
                    "outcomeUnknown": True}
        if (result.get("ok") and not result.get("pausedByUser") and not automated and not anonymous
                and (action == "release_control" or (action == "set_paused" and not req.get("paused")))):
            public = self.dispatch({"projectId": req["projectId"], "role": req["role"], "anonymous": True,
                                    "action": "release_control", "onlyIfAwake": True, "screenshot": False},
                                   timeout=max(0, deadline - time.monotonic()))
            if not public.get("ok"):
                return public
            if identity == ("@shared", "@shared"):
                self._clear_matching_public_pauses(req["projectId"], req["role"])
        with self._changed:
            if result.get("error") == TAKEOVER:
                result.update(worker._pause_state(project, role))
            return {**result, **self._counts()}

    def _clear_matching_public_pauses(self, current_project: str, current_role: str) -> None:
        controls_root = (self.data_dir / "browser-controls").resolve()
        if not controls_root.is_dir():
            return
        for marker in controls_root.glob("*/*/ca_paused"):
            try:
                resolved = marker.resolve()
                if not resolved.is_relative_to(controls_root):
                    continue
                if resolved.parent.name == current_role and resolved.parent.parent.name == current_project:
                    continue
                reason = resolved.read_text(encoding="utf-8").strip()
                if reason in ("sign_in", "composer"):
                    resolved.unlink(missing_ok=True)
            except OSError:
                pass

    def _drain(self, deadline: float) -> dict[str, Any]:
        with self._changed:
            self._draining = True
            count = self._counts()["awakeCount"]
            for worker in list(self._workers.values()):
                self._retire(worker)
            done = self._changed.wait_for(lambda: not self._workers, max(0, deadline-time.monotonic()))
            self._draining = False
            self._changed.notify_all()
            return {"ok": done, "closed": count - self._counts()["awakeCount"], **self._counts()}

    def shutdown(self) -> dict[str, Any]:
        self._stop.set()
        return self._drain(time.monotonic() + 25)


class _ProfileWorker:
    def __init__(self, data_dir: Path, identity: tuple[str, str]) -> None:
        self.identity = identity
        self.shared = identity == ("@shared", "@shared")
        self.connection = identity[1] if identity[0] == "@connection" else None
        self.account = identity[1] if identity[0] == "@account" else None
        self.grouped = self.shared or self.connection is not None or self.account is not None
        self.anonymous = identity[0].startswith("@anonymous/")
        self._temporary = None
        self.shared_root = (data_dir / "account-profiles" / self.account if self.account else
                            data_dir / "browser-connections" / self.connection
                            if self.connection else data_dir / "shared-browser")
        self.data_dir = data_dir
        self.profiles_root = ((self.shared_root / "tabs") if self.grouped else
                              (data_dir / "browser-profiles")).resolve()
        self.executor = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="browser")
        self.pending = 0
        self.closing = False
        self.last_used = time.monotonic()
        self._playwright = None
        self._sessions: dict[str, _ProfileSession] = {}
        self._last_actions: dict[str, tuple[str, float]] = {}
        self._last_signed_in: dict[str, bool] = {}
        # Raised from the request thread the moment the creator takes or returns control.
        self.control = 0
        self.applied_control = 0
        self.requests = {}
        self.automation = set()

    def interrupt(self, req, reason=None) -> None:
        if reason:
            pause = self._pause_file(self._profile_dir(req["projectId"], req["role"]))
            self.write_pause(pause, reason)
        self.control += 1
        for future in tuple(self.automation):
            future.cancel()

    def cancel_request(self, req):
        for future, original in tuple(self.requests.items()):
            if (original.get("request_id") == req.get("request_id") and req.get("request_id")
                    and original["fromAgent"] == req["fromAgent"]
                    and (original["projectId"], original["role"]) == (req["projectId"], req["role"])):
                original["_cancelled"].set()
                future.cancel()
                return True
        return False

    def _storage(self, project_id: str, role: str) -> Path:
        storage = (self.shared_root if self.account else self.shared_root / "site-data"
                   if self.grouped else self._profile_dir(project_id, role))
        if self.connection and not storage.resolve().is_relative_to(self.data_dir.resolve() / "browser-connections"):
            raise ValueError("Invalid browser connection storage.")
        return storage

    def _sign_in_open(self, project_id: str, role: str) -> bool:
        """Whether the creator's sign-in window is open."""
        name = str(self._storage(project_id, role))
        with _SIGN_IN_LOCK:
            proc = _SIGN_IN_WINDOWS.get(name)
            if proc is None:
                return False
            if proc.poll() is None:
                return True
            del _SIGN_IN_WINDOWS[name]
        return False

    def _user_agent(self, exe: str) -> str | None:
        """Chrome on Windows with the version this browser really is."""
        if exe not in _USER_AGENTS:
            try:
                probe = self._ensure_pw().chromium.launch(executable_path=exe, headless=True)
                major = probe.version.split(".")[0]
                probe.close()
                _USER_AGENTS[exe] = USER_AGENT.replace("131.0.0.0", f"{int(major)}.0.0.0")
            except Exception:
                _USER_AGENTS[exe] = None
        return _USER_AGENTS[exe]

    @property
    def evictable(self) -> bool:
        return not self.pending and not self.closing and not any(s.visible for s in self._sessions.values())

    def pump(self):
        for key, session in list(self._sessions.items()):
            try:
                pages = session.pages()
                if pages:
                    pages[0].wait_for_timeout(15)
                    session.save_tabs_meta()
            finally:
                if session.closed or not session.pages():
                    self._sessions.pop(key, None)
                    session.close()
                    if session.visible:
                        self._clear_composer_pause(session.profile_dir)

    def execute(self, req, deadline):
        if self.closing or time.monotonic() >= deadline:
            return {"ok": False, "error": "Browser request expired before starting."}
        try:
            for key, session in list(self._sessions.items()):
                if session.closed:
                    del self._sessions[key]
            key = _profile_key(req["projectId"], req["role"])
            if req.get("onlyIfAwake") and key not in self._sessions and req["action"] not in OWNER_CONTROL:
                req = {**req, "action": "status"}
            try:
                self._check_cancelled(req)
                result = self._handle(req)
                self._check_cancelled(req)
            except _Stop as stop:
                sess = self._sessions.get(key)
                if sess is not None and stop.payload.get("staleSnapshot"):
                    sess.refs = None
                result = dict(stop.payload)
            if key in self._sessions:
                sess = self._sessions[key]
                result.update(awake=True, hasSavedProfile=not self.anonymous, lastAction=sess.last_action,
                              **sess.revision(sess.active_page()))
            return self._observation(req, key, result)
        except Exception as exc:
            # Never repeat a click, upload or submission after a disconnected browser.
            for key, session in list(self._sessions.items()):
                browser = session.context.browser
                if session.closed or (browser is not None and not browser.is_connected()):
                    self._sessions.pop(key)
                    session.close()
                    if session.visible:
                        self._clear_composer_pause(session.profile_dir)
            try:
                self._check_cancelled(req)
            except _Stop as stop:
                return self._observation(req, key, dict(stop.payload))
            transient = type(exc).__name__ in ("TargetClosedError", "TimeoutError")
            return {"ok": False, "error": "The browser did not finish the request.", "transient": transient}

    def _pause_file(self, directory):
        if self.anonymous:
            return self.public_pause_file(self.data_dir, self.identity[0].removeprefix("@anonymous/"), self.identity[1])
        return (self.shared_root if self.grouped else directory) / "ca_paused"

    @staticmethod
    def public_pause_file(data_dir, project, role):
        return data_dir / "browser-controls" / project / role / "ca_paused"

    @staticmethod
    def write_pause(path, reason):
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists() or reason == "sign_in":
            path.write_text(reason, encoding="utf-8")

    def _pause_state(self, project, role):
        pause = self._pause_file(self._profile_dir(project, role))
        try:
            reason = pause.read_text(encoding="utf-8") or "takeover"
        except FileNotFoundError:
            reason = ""
        return {"pausedByUser": bool(reason), "paused": bool(reason), "pause_reason": reason}

    def _clear_composer_pause(self, directory: Path) -> None:
        if any(s.visible for s in self._sessions.values()):
            return
        pause = self._pause_file(directory)
        try:
            if pause.read_text(encoding="utf-8").strip() == "composer":
                pause.unlink(missing_ok=True)
        except OSError:
            pass

    def _clear_stale_owner_pause(self, project_id: str, role: str) -> None:
        pause = self._pause_file(self._profile_dir(project_id, role))
        try:
            reason = pause.read_text(encoding="utf-8").strip()
        except FileNotFoundError:
            return
        except OSError:
            return
        if reason == "sign_in" and not self._sign_in_open(project_id, role):
            pause.unlink(missing_ok=True)
        elif reason == "composer" and not any(s.visible for s in self._sessions.values()):
            pause.unlink(missing_ok=True)

    def _cached_signed_in(self, project_id: str, role: str) -> dict[str, bool]:
        if self._last_signed_in:
            return {name: bool(self._last_signed_in.get(name, False)) for name in SIGN_IN_SITES}
        storage = self._storage(project_id, role)
        cookie_db = next(
            (p for p in (storage / "Default" / "Network" / "Cookies", storage / "Default" / "Cookies") if p.is_file()),
            None,
        )
        results = {name: False for name in SIGN_IN_SITES}
        if cookie_db is None:
            return results
        now_us = int((time.time() + 11644473600) * 1_000_000)
        conn = None
        try:
            # Read cookie names and expiry only — never values or encrypted_value.
            uri = f"{cookie_db.resolve().as_uri()}?mode=ro&immutable=1"
            conn = sqlite3.connect(uri, uri=True, timeout=0.5)
            rows = conn.execute("SELECT host_key, name, expires_utc FROM cookies").fetchall()
            present: set[tuple[str, str]] = set()
            for host_key, name, expires_utc in rows:
                if not name or not host_key:
                    continue
                if expires_utc and int(expires_utc) <= now_us:
                    continue
                present.add((str(host_key).lower().lstrip("."), str(name)))
            for site_name, (_login_url, origin, cookie_names) in SIGN_IN_SITES.items():
                target_host = (urllib.parse.urlsplit(origin).hostname or "").lower().removeprefix("www.")
                results[site_name] = any(
                    c_name in cookie_names and (c_host == target_host or c_host.endswith("." + target_host))
                    for c_host, c_name in present
                )
        except (sqlite3.Error, OSError, ValueError):
            pass
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
        return results

    def _review_frame(self, sess, req):
        # A closed external sign-in window leaves automation paused. Only
        # render a verified dashboard to the owner, never an agent snapshot.
        if (not req or not req.get("pane") or req.get("fromAgent") or self.anonymous
                or sess.visible or req.get("action") not in ("status", "screenshot")
                or self._sign_in_open(req["projectId"], req["role"])):
            return False
        pg = sess.active_page()
        return any(pg is entry[0] and _dashboard_url(name, pg.url)
                   for name, entry in sess.dashboard_tabs.items()) and not self._auth_page(pg)

    def _auth_redacted(self, sess, req=None):
        try:
            if self._pause_file(sess.profile_dir).read_text(encoding="utf-8") == "sign_in":
                return not self._review_frame(sess, req)
        except FileNotFoundError:
            pass
        return self._auth_page(sess.active_page())

    @staticmethod
    def _auth_page(pg):
        if _auth_url(pg.url):
            return True
        try:
            return pg.evaluate(_AUTH_DOM)
        except Exception:
            return True

    def _observation(self, req, key, result):
        pause = self._pause_state(req["projectId"], req["role"])
        result.update(pause)
        sess = self._sessions.get(key)
        redacted = result.get("auth_redacted") is True or (
            pause["pause_reason"] == "sign_in" and sess is None)
        if sess and not redacted:
            redacted = self._auth_redacted(sess, req)
        result["auth_redacted"] = bool(redacted)
        result["clean_url"] = "" if redacted else clean_url(result.get("url") or "")
        result["anonymous"] = self.anonymous
        if redacted:
            if sess:
                sess.refs = None
                sess.console_errors.clear()
            for field in ("imageBase64", "path", "lastPngPath", "lastPngAt", "bytes", "frameId"):
                result.pop(field, None)
            result.update(title="", url="", text="", elements=[], elementsText="", consoleErrors=[], tabs=[],
                          needsUser=True, blockerReason="Finish sign-in or verification in the browser.",
                          lastAction="Waiting for secure sign-in or verification")
            if result.get("ok") is False and not result.get("staleSnapshot") and not result.get("cancelled"):
                result["error"] = "Finish sign-in or verification in the browser."
        return result

    def _sleep(self, key):
        sess = self._sessions.pop(key, None)
        if sess is not None:
            sess.close(tabs_only=bool(self._sessions))
            if sess.visible:
                self._clear_composer_pause(sess.profile_dir)
        return sess

    def _close_context(self):
        # Checkpoint every tab group before closing the shared context once.
        for key in list(self._sessions):
            self._sleep(key)

    def _profile_dir(self, project_id: str, role: str) -> Path:
        if self.anonymous:
            if self._temporary is None:
                self._temporary = tempfile.TemporaryDirectory(prefix="creator-public-browser-")
            return Path(self._temporary.name)
        p_seg = _safe_segment(project_id, "home")
        r_seg = _safe_segment(role, "manager")
        target = (self.profiles_root / p_seg / r_seg).resolve()
        if not str(target).startswith(str(self.profiles_root) + os.sep):
            raise ValueError("Invalid profile path.")
        return target

    def _ensure_pw(self) -> Any:
        if self._playwright is None:
            from playwright.sync_api import sync_playwright

            self._playwright = sync_playwright().start()
        return self._playwright

    def _close_all(self) -> None:
        self._close_context()
        if self._playwright is not None:
            try:
                self._playwright.stop()
            except Exception:
                pass
            self._playwright = None
        if self._temporary is not None:
            self._temporary.cleanup()
            self._temporary = None

    def _install_route_guard(self, context: Any) -> None:
        def guard(route: Any) -> None:
            try:
                req = route.request
                if req.is_navigation_request():
                    u = req.url or ""
                    if u != "about:blank":
                        ok, _ = is_safe_public_url(u, allow_blank=True)
                        if not ok or (self.anonymous and not resumable_url(u)):
                            route.abort("blockedbyclient")
                            return
                    gate = self._gate_for(req)
                    if self.anonymous and u != "about:blank" and req.method.upper() == "GET":
                        self._follow(route, gate or {"hosts": set()})
                        return
                    if gate and gate["hosts"] and req.method.upper() == "GET" and (
                            not _on(gate["hosts"], u) or carries_address(u)):
                        self._follow(route, gate)
                        return
                route.continue_()
            except Exception:
                try:
                    route.abort("blockedbyclient")
                except Exception:
                    pass

        context.route("**/*", guard)

    def _follow(self, route: Any, gate: dict) -> None:
        """An address outside the creator's accounts may bounce into one.

        The browser follows redirects without asking, so this hop is fetched
        without following and the next address is judged before it is opened.
        """
        try:
            answer = route.fetch(max_redirects=0, timeout=20000)
        except Exception:
            route.abort("failed")
            return
        target = answer.headers.get("location") if 300 <= answer.status < 400 else None
        if not target:
            route.fulfill(response=answer)
            return
        target = urllib.parse.urljoin(route.request.url, target)
        ok, _ = is_safe_public_url(target)
        if not ok or (self.anonymous and not resumable_url(target)):
            route.abort("blockedbyclient")
        elif (self.anonymous or _on(gate["hosts"], target)) and effectful_url(target):
            gate["blocked"].append(EFFECT_ADDRESS)
            route.abort("blockedbyclient")
        else:
            # A fresh navigation, so the next hop is judged the same way.
            route.fulfill(status=200, content_type="text/html",
                          body="<script>location.replace(%s)</script>" % json.dumps(target).replace("<", "\\u003c"))

    def _gate_for(self, req: Any) -> dict | None:
        try:
            page = req.frame.page
        except Exception:
            page = None
        sessions = list(self._sessions.values())
        owner = next((s for s in sessions if page in s._owned), None)
        if owner is not None:
            return owner.gate
        # A window that opened a moment ago belongs to whoever is acting.
        return next((s.gate for s in sessions if s.gate is not None), None)

    def _install_effect_gate(self, context: Any) -> None:
        """Stops what a page tries to send while an agent drives it.

        The control an agent pressed is judged first; this judges what the
        page then does, whatever the control looked like or was called.
        """
        def gate_route(route: Any) -> None:
            try:
                req = route.request
                gate = self._gate_for(req)
                if gate is not None:
                    cancel = gate.get("cancel")
                    if (cancel is not None and cancel.is_set()) or gate.get("control", self.control) != self.control:
                        route.abort("blockedbyclient")
                        return
                    method, url = req.method.upper(), req.url or ""
                    reason = None
                    if req.is_navigation_request():
                        if method not in ("GET", "HEAD"):
                            reason = SUBMITS
                        elif (self.anonymous or _on(gate["hosts"], url)) and effectful_url(url):
                            reason = EFFECT_ADDRESS
                    elif self.anonymous or (time.monotonic() < gate["until"] and
                                            (_on(gate["hosts"], url) or _on(gate["hosts"], req.frame.url))):
                        if method not in ("GET", "HEAD", "OPTIONS"):
                            reason = AMBIGUOUS
                        elif effectful_url(url):
                            reason = EFFECT_ADDRESS
                    if reason:
                        gate["blocked"].append(reason)
                        route.abort("blockedbyclient")
                        return
                route.fallback()
            except Exception:
                try:
                    route.abort("blockedbyclient")
                except Exception:
                    pass

        context.route("**/*", gate_route)

    def _account_hosts(self, sess: _ProfileSession) -> set[str]:
        """Sites this profile may be signed in to. Names only; values never leave the browser."""
        if not self.grouped and (sess.profile_dir / "ca_public").is_file():
            return set()
        hosts = set()
        for cookie in sess.context.cookies():
            if cookie.get("value") and (cookie.get("httpOnly") or _AUTH_NAME.search(cookie.get("name") or "")):
                hosts.add(str(cookie.get("domain") or "").lstrip(".").lower())
        try:
            pg = sess.active_page()
            if pg.url.startswith(("http://", "https://")) and _AUTH_NAME.search(pg.evaluate(
                    "() => { try { return Object.keys(localStorage).concat(Object.keys(sessionStorage)).join(' ') }"
                    " catch (e) { return '' } }")):
                hosts.add(_host(pg.url))
        except Exception:
            pass
        hosts.discard("")
        return hosts

    def _account(self, sess: _ProfileSession, url: str) -> str:
        """Which account a page is using, as a value that means nothing outside this process."""
        try:
            held = sorted((c.get("name") or "", c.get("value") or "") for c in sess.context.cookies([url])
                          if c.get("httpOnly") or _AUTH_NAME.search(c.get("name") or ""))
        except Exception:
            return ""
        return hashlib.sha256(_SALT + repr(held).encode()).hexdigest() if held else ""

    def _drive(self, sess: _ProfileSession, req: dict[str, Any], *, typing: bool = False) -> set[str]:
        """Marks who is acting. An agent's pages are gated; the creator's are not."""
        if not req.get("fromAgent"):
            sess.gate = None
            return set()
        hosts = self._account_hosts(sess)
        # Something stopped between two actions is still reported, on this one.
        earlier = sess.gate["blocked"] if sess.gate else []
        sess.gate = {"hosts": hosts, "until": float("inf") if typing else 0.0, "blocked": earlier,
                     "control": req.get("_control", self.control), "cancel": req.get("_cancelled")}
        return hosts

    def _still_agent(self, req: dict[str, Any], pause_file: Path) -> None:
        """Called just before each input: the creator may have taken over since it was asked."""
        self._check_cancelled(req)
        if req.get("fromAgent") and (req.get("_control", self.control) != self.control or pause_file.is_file()):
            raise _Stop(TAKEOVER, pausedByUser=pause_file.is_file(), staleSnapshot=True)

    def _check_cancelled(self, req):
        cancel = req.get("_cancelled")
        if cancel is not None and cancel.is_set():
            raise _Stop("Browser request cancelled.", cancelled=True)
        if req.get("fromAgent") and req.get("_control", self.control) != self.control:
            raise _Stop(TAKEOVER, staleSnapshot=True)

    def _issue(self, sess: _ProfileSession, from_agent: bool) -> None:
        """Refs belong to the snapshot the agent just received, and to nothing later."""
        if not from_agent:
            sess.refs = None
            return
        pg = sess.active_page()
        try:
            sess.sigs = pg.evaluate(JS_SIGNATURES)
        except Exception:
            sess.sigs = {}
        account = self._account(sess, pg.url)
        sess.refs = (sess.epoch, pg, pg.url, account)

    def _settle(self, sess: _ProfileSession) -> None:
        gate = sess.gate
        if gate is None:
            return
        gate["until"] = min(gate["until"], time.monotonic() + 3.0)
        if gate["blocked"]:
            reason = gate["blocked"][0]
            gate["blocked"] = []
            raise _Stop(reason + " The page tried anyway and the request was stopped before it left the browser.",
                        needsUser=True, staleSnapshot=True)

    def _url_held(self, sess: _ProfileSession, hosts: set[str], url: str) -> None:
        if (self.anonymous or _on(hosts, url)) and effectful_url(url):
            raise _Stop(EFFECT_ADDRESS, needsUser=True)

    def _ensure_session(self, project_id: str, role: str, *, visible: bool | None = None,
                        replacing_active: bool = False) -> _ProfileSession:
        key = _profile_key(project_id, role)
        existing = self._sessions.get(key)
        other = next(iter(self._sessions.values()), None)
        if other and (visible is True and (not other.visible or existing is None)
                      or other.visible and visible is False):
            self._close_context()
            existing = other = None
        if existing is not None:
            if visible is not None and existing.visible != visible:
                # Relaunch the EXACT same persistent profile in the requested mode.
                existing.close()
                del self._sessions[key]
            else:
                existing.last_used = time.monotonic()
                return existing

        want_visible = bool(visible) if visible is not None else False
        exe = find_chromium_exe(require_gui=want_visible)
        if not exe:
            raise RuntimeError(
                "No local Chromium/Chrome/Edge executable found. Install Playwright Chromium or Microsoft Edge."
            )
        profile_dir = self._profile_dir(project_id, role)
        fresh = not self.grouped and not (profile_dir.exists() and any(profile_dir.iterdir()))
        profile_dir.mkdir(parents=True, exist_ok=True)
        if fresh:
            # Nobody has signed in here. Stays until the creator uses this profile personally.
            (profile_dir / "ca_public").touch()
        if self.grouped and other:
            if other.visible:
                raise RuntimeError("Finish the shared sign-in window before opening another browser.")
            if len(self._sessions) >= 6:
                oldest = min(self._sessions.values(), key=lambda s: s.last_used)
                self._sleep(oldest.key)
            context = other.context
            initial = context.new_page()
        else:
            storage = self._storage(project_id, role)
            context = self._launch(storage, exe, want_visible)
            initial = context.pages[0] if context.pages else context.new_page()
        sess = _ProfileSession(key, project_id, role, profile_dir, context, visible=want_visible)
        sess.claim(initial)
        if want_visible:
            # A visible window holds one session, so tabs opened from its toolbar belong to it.
            context.on("page", lambda pg: sess.claim(pg, activate=False))
        self._restore(sess, replacing_active)
        self._set_action(key, sess, "Visible window open" if want_visible else "Browser ready")
        return sess

    def _launch(self, storage, exe, want_visible):
        pw = self._ensure_pw()
        args = [
            "--disable-blink-features=AutomationControlled",
            f"--window-size={VIEWPORT_W},{VIEWPORT_H + 80}",
        ]
        if not want_visible:
            args.append("--disable-dev-shm-usage")
        context = pw.chromium.launch_persistent_context(
            user_data_dir=str(storage),
            executable_path=exe,
            headless=not want_visible,
            viewport={"width": VIEWPORT_W, "height": VIEWPORT_H},
            # The window the creator sees says what it is; background pages
            # would otherwise announce themselves as a headless browser.
            user_agent=None if want_visible else self._user_agent(exe),
            args=args,
            ignore_https_errors=False,
        )
        self._install_route_guard(context)
        # Registered last so it is asked first.
        self._install_effect_gate(context)
        return context

    def _restore(self, sess, replacing_active):
        self._sessions[sess.key] = sess
        profile_dir = sess.profile_dir
        # Commit background navigations without serial waits for every page to render.
        urls, active = saved_tabs(profile_dir)
        for index, url in enumerate(urls):
            pg = sess.active_page() if index == 0 else sess.new_page()
            if index == active and replacing_active:
                continue
            if is_safe_public_url(url)[0]:
                try:
                    pg.goto(url, wait_until="commit", timeout=5000)
                except Exception:
                    pass
        if urls:
            pg = sess.pages()[active]
            sess.activate(pg)
            pg.bring_to_front()
            if not replacing_active:
                wait_for_content(pg)

    def _set_action(self, key: str, sess: _ProfileSession | None, msg: str) -> None:
        ts = time.time()
        self._last_actions[key] = (msg, ts)
        if sess is not None:
            sess.last_action = msg
            sess.last_action_at = ts

    def _tabs_payload(self, sess: _ProfileSession) -> list[dict[str, Any]]:
        out = []
        for idx, pg in enumerate(sess.pages()):
            try:
                title = (pg.title() or "").strip()
            except Exception:
                title = ""
            try:
                url = (pg.url or "").strip()
            except Exception:
                url = ""
            if self._auth_page(pg):
                title, url = "Secure page", ""
            out.append({
                "index": idx,
                "active": idx == sess.active_index,
                "title": (title or url or "New tab")[:100],
                "url": url,
                "clean_url": clean_url(url),
                **sess.revision(pg),
            })
        return out

    def _capture_png(self, sess: _ProfileSession, output_dir: str | None = None, *, include_base64: bool = True) -> dict[str, Any]:
        if self._auth_redacted(sess):
            return {"auth_redacted": True}
        pg = sess.active_page()
        out_root = Path(output_dir).resolve() if output_dir else (self.data_dir / "Outputs" / _safe_segment(sess.project_id, "general"))
        browser_out = out_root / "browser"
        browser_out.mkdir(parents=True, exist_ok=True)
        fname = f"{_safe_segment(sess.role, 'agent')}-latest.png"
        png_path = browser_out / fname
        raw = pg.screenshot(type="png", full_page=False, timeout=8000,
                            mask=[pg.locator('input[type="password"],input[autocomplete="one-time-code"]')])
        if self._auth_redacted(sess):
            return {"auth_redacted": True}
        if not output_dir and include_base64:
            return {"imageBase64": base64.b64encode(raw).decode("ascii"), "bytes": len(raw)}
        png_path.write_bytes(raw)
        sess.last_png_path = str(png_path)
        sess.last_png_at = time.time()
        res: dict[str, Any] = {
            "path": str(png_path),
            "bytes": len(raw),
        }
        if include_base64 and len(raw) <= 2_200_000:
            res["imageBase64"] = base64.b64encode(raw).decode("ascii")
        return res

    def _pane_frame(self, sess, req):
        # Render only the owner's preview. Never resize a manual sign-in window.
        if sess.visible or self._auth_redacted(sess, req):
            return {}
        pg = sess.active_page()
        width, height = req.get("paneWidth"), req.get("paneHeight")
        if isinstance(width, int) and isinstance(height, int):
            size = {"width": max(360, min(1920, width)), "height": max(240, min(1440, height))}
            # Studio collapses analytics cards at narrow mobile widths.
            if any(tab[0] is pg for tab in sess.dashboard_tabs.values()):
                size = {"width": max(1220, size["width"]), "height": max(850, size["height"])}
            if pg.viewport_size != size:
                pg.set_viewport_size(size)
        size = pg.viewport_size or {"width": VIEWPORT_W, "height": VIEWPORT_H}
        raw = pg.screenshot(type="jpeg", quality=80, timeout=3500,
                            mask=[pg.locator('input[type="password"],input[autocomplete="one-time-code"]')])
        if self._auth_redacted(sess, req):
            return {"auth_redacted": True}
        frame = hashlib.blake2s(raw, digest_size=12).hexdigest()
        result = {"frameId": frame, "frameWidth": size["width"], "frameHeight": size["height"]}
        if req.get("lastFrame") != frame:
            result["imageBase64"] = base64.b64encode(raw).decode("ascii")
        return result

    def _preview(self, sess, req, output_dir):
        # Agent actions already return readable text and controls. Render only
        # for the human viewport or an explicitly requested snapshot.
        if req.get("fromAgent") and req.get("action") != "snapshot":
            return {}
        if not req.get("screenshot", True):
            return {}
        try:
            if req.get("pane") and not req.get("fromAgent"):
                return self._pane_frame(sess, req)
            return self._capture_png(sess, output_dir,
                                     include_base64=bool(req.get("includeBase64", not req.get("fromAgent"))))
        except Exception:
            return {}

    def _snapshot_data(self, sess: _ProfileSession) -> dict[str, Any]:
        if self._auth_redacted(sess):
            sess.refs = None
            sess.console_errors.clear()
            sess.needs_user = True
            sess.blocker_reason = "Finish sign-in or verification in the browser."
            return {"title": "", "url": "", "elements": [], "elementsText": "", "text": "",
                    "needsUser": True, "blockerReason": sess.blocker_reason, "auth_redacted": True}
        pg = sess.active_page()
        snap = pg.evaluate(JS_SNAPSHOT_SCRIPT, MAX_ELEMENTS)
        sess.needs_user = bool(snap.get("needsUser"))
        sess.blocker_reason = str(snap.get("blockerReason") or "")
        return {
            "title": snap.get("title") or "",
            "url": snap.get("url") or pg.url or "",
            "elements": snap.get("elements") or [],
            "elementsText": _format_elements_text(snap.get("elements") or []),
            "text": snap.get("text") or "",
            "needsUser": sess.needs_user,
            "blockerReason": sess.blocker_reason,
            "consoleErrors": list(sess.console_errors[-8:]),
            "scrollY": snap.get("scrollY") or 0,
            "scrollHeight": snap.get("scrollHeight") or 0,
            "innerHeight": snap.get("innerHeight") or VIEWPORT_H,
        }

    def _status_payload(self, key: str, project_id: str, role: str) -> dict[str, Any]:
        sess = self._sessions.get(key)
        last_msg, last_ts = self._last_actions.get(key, ("Sleeping (lazy launch)", 0.0))
        profile_dir = self._profile_dir(project_id, role)
        has_saved = profile_dir.exists() and any(profile_dir.iterdir())
        if sess is None:
            urls, active_index = saved_tabs(profile_dir)
            sleeping_tabs = [
                {"index": i, "active": i == active_index, "title": u, "url": u}
                for i, u in enumerate(urls)
            ]
            return {
                "ok": True,
                "profileKey": key,
                "projectId": project_id,
                "role": role,
                "awake": False,
                "visible": False,
                "pausedByUser": self._pause_file(profile_dir).is_file(),
                "hasSavedProfile": has_saved,
                "url": urls[active_index] if urls else "",
                "title": "",
                "tabs": sleeping_tabs,
                "lastAction": last_msg,
                "lastActionAt": last_ts,
                "needsUser": False,
                "blockerReason": "",
                "consoleErrors": [],
            }
        tabs = self._tabs_payload(sess)
        active = next((t for t in tabs if t["active"]), tabs[0] if tabs else {"url": "", "title": ""})
        return {
            "ok": True,
            "profileKey": key,
            "shared": self.shared,
            "projectId": project_id,
            "role": role,
            "awake": True,
            "visible": sess.visible,
            "pausedByUser": self._pause_file(profile_dir).is_file(),
            "hasSavedProfile": has_saved,
            "url": active["url"],
            "title": active["title"],
            "tabs": tabs,
            "lastAction": sess.last_action,
            "lastActionAt": sess.last_action_at,
            "needsUser": sess.needs_user,
            "blockerReason": sess.blocker_reason,
            "consoleErrors": list(sess.console_errors[-8:]),
            "lastPngPath": sess.last_png_path,
            "lastPngAt": sess.last_png_at,
        }

    def _verdict(self, loc: Any, hosts: set[str], page_url: str, how: str) -> str | None:
        """Why an agent may not do this to this control, or None.

        Decided from what the control is, not from the words on it: on a site
        the creator is signed in to, only plain links, read-only forms and
        open/close controls are known to be safe. Everything else stops.
        """
        c = loc.evaluate(JS_CONTROL)
        signed = _on(hosts, page_url)
        form = c.get("form")
        if c["file"]:
            return UPLOAD
        if how == "type":
            return CREDENTIAL if c["credential"] else None
        if how == "hover":
            return None
        if how == "select":
            # A choice may save a setting as it is made. Only one inside a read-only form is known to be safe.
            return AMBIGUOUS if signed and not (form and form["method"] == "get" and not form["guarded"]) else None
        if is_public_action(c["label"]):
            return HELD

        def submit() -> str | None:
            if any(is_public_action(label) for label in form["labels"]):
                return HELD
            if form["method"] != "get":
                return SUBMITS
            if form["guarded"]:
                return CREDENTIAL
            if _on(hosts, form["action"]) and effectful_url(form["action"]):
                return EFFECT_ADDRESS
            return None

        if c["submits"]:
            return submit()
        if c["editable"]:
            if how != "enter":
                return None
            if form and not c["multiline"]:
                return submit()
            return AMBIGUOUS if signed else None
        if c["tag"] in ("body", "html"):
            return None
        if c["tag"] == "a" and c["href"].startswith(("http://", "https://")) and not c["rawHref"].startswith("#"):
            return EFFECT_ADDRESS if _on(hosts, c["href"]) and effectful_url(c["href"]) else None
        if c["disclosure"]:
            return None
        return AMBIGUOUS if signed else None

    def _judge(self, req: dict[str, Any], loc: Any, hosts: set[str], page_url: str, how: str) -> None:
        if req.get("fromAgent"):
            reason = self._verdict(loc, hosts, page_url, how)
            if reason:
                raise _Stop(reason, needsUser=True)

    def _locate_ref(self, pg: Any, ref: str, sess: _ProfileSession | None = None, from_agent: bool = False) -> Any:
        cleaned = (ref or "").strip().lstrip("[]")
        if not re.match(r"^e\d+$", cleaned):
            raise ValueError(f"Invalid element ref '{ref}'. Call snapshot first and pass refs like e1, e2.")
        if from_agent and sess is not None:
            account = self._account(sess, pg.url)
            if sess.refs != (sess.epoch, pg, pg.url, account):
                raise _Stop(STALE, staleSnapshot=True)
        loc = pg.locator(f'[data-ca-ref="{cleaned}"]').first
        if loc.count() == 0:
            raise LookupError(f"Ref [{cleaned}] is stale or missing. Call snapshot to refresh refs.")
        if from_agent and sess is not None:
            now = loc.evaluate("e => (%s)()[e.getAttribute('data-ca-ref')]" % JS_SIGNATURES)
            if sess.sigs.get(cleaned) != now:
                raise _Stop(STALE, staleSnapshot=True)
        return loc

    def _handle(self, req: dict[str, Any]) -> dict[str, Any]:
        action = str(req.get("action") or "").strip().lower()
        project_id = str(req.get("projectId") or "home").strip()
        role = str(req.get("role") or "creator-manager").strip()
        from_agent = bool(req.get("fromAgent", False))
        if self.anonymous:
            if action == "signed_in":
                return {"ok": True, "signedIn": False}
            if action == "signed_in_all":
                return {"ok": True, "sites": {k: False for k in SIGN_IN_SITES}}
            if action == "sync_analytics":
                return {"ok": False, "error": "Analytics sync must be started by the creator in Accounts."}
            if action not in ("status", "tabs", "open", "snapshot", "screenshot", "click", "type",
                              "press", "select", "hover", "scroll", "back", "forward",
                              "reload", "wait", "new_tab", "switch_tab", "close_tab",
                              "stop", "takeover", "release_control", "set_paused"):
                return {"ok": False, "error": "Action is unavailable in a public browser."}
            if req.get("url") and not resumable_url(str(req["url"])):
                return {"ok": False, "error": "Private or invalid browser address."}
        pane = req.get("pane") is True and not from_agent
        output_dir = req.get("outputDir")
        key = _profile_key(project_id, role)

        pause_file = self._pause_file(self._profile_dir(project_id, role))
        if from_agent and action in (*OWNER_CONTROL, "sleep", "sleep_all"):
            return {
                "ok": False,
                "error": f"Action '{action}' requires direct user control in the Browser tab.",
            }
        if from_agent and action not in ("status", "tabs", "signed_in") \
                and req.get("_control", self.control) != self.control:
            # Asked before the creator stepped in. It is dropped, never replayed.
            return {"ok": False, "error": TAKEOVER, "staleSnapshot": True, "pausedByUser": pause_file.is_file()}
        current = self._sessions.get(key)
        if from_agent and self.applied_control != self.control:
            for session in self._sessions.values():
                session.invalidate()
            self.applied_control = self.control
        if "expected_tab_id" in req or "expected_generation" in req:
            revision = current.revision(current.active_page()) if current else {}
            if (current is None or
                    req.get("expected_tab_id", revision["tab_id"]) != revision["tab_id"] or
                    req.get("expected_generation", revision["page_generation"]) != revision["page_generation"]):
                raise _Stop(STALE, staleSnapshot=True)
        if not from_agent and (action in OWNER_CONTROL or action in OWNER_INPUT):
            touched = self._sessions.get(key)
            if touched is not None:
                touched.gate = None
            for session in self._sessions.values():
                session.invalidate()
            self.applied_control = self.control
            if action in ("click", "type", "press", "select", "pop_out", "sign_in"):
                (self._profile_dir(project_id, role) / "ca_public").unlink(missing_ok=True)
        if action == "stop":
            self._set_action(key, self._sessions.get(key), "Automated work stopped")
            return self._status_payload(key, project_id, role)
        if self._sign_in_open(project_id, role):
            if action in ("status", "tabs", "screenshot", "signed_in", "signed_in_all"):
                payload = {**self._status_payload(key, project_id, role), "signInOpen": True, "visible": True,
                           "pausedByUser": True, "lastAction": "Sign-in window open"}
                if action == "signed_in_all":
                    payload["sites"] = self._cached_signed_in(project_id, role)
                elif action == "signed_in":
                    site_name = str(req.get("site") or "").strip().lower()
                    if site_name in SIGN_IN_SITES:
                        payload["signedIn"] = self._cached_signed_in(project_id, role).get(site_name, False)
                return payload
            return {"ok": False, "pausedByUser": True, "signInOpen": True,
                    "error": "The creator is signing in. Close the sign-in window to continue."}
        if action == "sign_in":
            raw_sites = req.get("sites")
            urls: list[str] = []
            if isinstance(raw_sites, list) and raw_sites:
                seen_urls: set[str] = set()
                for entry in raw_sites:
                    site = SIGN_IN_SITES.get(str(entry or "").strip().lower())
                    if site is None:
                        continue
                    ok, url = is_safe_public_url(site[0])
                    if ok and url not in seen_urls:
                        seen_urls.add(url)
                        urls.append(url)
                if not urls:
                    return {"ok": False, "error": "No valid sign-in sites were requested."}
            else:
                site = SIGN_IN_SITES.get(str(req.get("site") or "").strip().lower())
                ok, url = is_safe_public_url(site[0] if site else str(req.get("url") or ""))
                if not ok:
                    return {"ok": False, "error": url}
                urls = [url]
            exe = find_chromium_exe(require_gui=True)
            if not exe:
                return {"ok": False, "error": "The browser that comes with Creator Agent is missing. Reinstall the app."}
            self._close_context()
            storage = self._storage(project_id, role)
            storage.mkdir(parents=True, exist_ok=True)
            pause_file.parent.mkdir(parents=True, exist_ok=True)
            pause_file.write_text("sign_in", encoding="utf-8")
            try:
                proc = subprocess.Popen([exe, f"--user-data-dir={storage}", "--no-first-run",
                                         "--no-default-browser-check", "--password-store=basic", "--new-window", *urls])
            except OSError:
                return {"ok": False, "error": "The sign-in window could not open."}
            with _SIGN_IN_LOCK:
                _SIGN_IN_WINDOWS[str(storage)] = proc
            self._set_action(key, None, "Sign-in window open")
            return {**self._status_payload(key, project_id, role), "signInOpen": True, "visible": True,
                    "pausedByUser": True}
        if action == "prepare_post":
            site = str(req.get("site") or "").strip().lower()
            if from_agent or self.anonymous or site not in COMPOSERS or req.get("confirmed") is not True:
                return {"ok": False, "error": "Review this draft on the owner PC first."}
            raw_title = req.get("title")
            title = "" if raw_title is None else str(raw_title)
            if len(title) > 200:
                return {"ok": False, "error": "Check the title length."}
            text = str(req.get("text") or "")
            if len(text) > 12000:
                return {"ok": False, "error": "Check the draft length."}
            attachment = req.get("attachment")
            if attachment is not None and (not isinstance(attachment, dict) or attachment.get("confirmed") is not True):
                return {"ok": False, "error": "Confirm the attachment before staging."}
            has_attachment = _valid_attachment(site, attachment) is not None if attachment is not None else False
            if not text.strip() and not has_attachment:
                return {"ok": False, "error": "Check the draft length."}
            sess = self._ensure_session(project_id, role, visible=True)
            self._clear_stale_owner_pause(project_id, role)
            self.write_pause(pause_file, "composer")
            pg = sess.new_page()
            sess.activate(pg)
            try:
                pg.goto(COMPOSERS[site], wait_until="domcontentloaded", timeout=22000)
                pg.bring_to_front()
                target = SIGN_IN_SITES[site]
                if self._auth_page(pg) or not any(
                    c.get("value") and c.get("name") in target[2] for c in sess.context.cookies([target[1]])
                ):
                    return {
                        "ok": False,
                        "needsSignIn": True,
                        "site": site,
                        "error": "Sign in to this site in Accounts first.",
                    }
                title_filled = False
                filled = False
                attached = False
                if site in ("youtube", "tiktok", "instagram"):
                    _open_composer(pg, site)
                    if has_attachment:
                        attached = _stage_media(pg, site, attachment)
                        if not attached and site in COMPOSER_FALLBACKS and not self._auth_page(pg):
                            pg.goto(COMPOSER_FALLBACKS[site], wait_until="domcontentloaded", timeout=22000)
                            if self._auth_page(pg) or not any(
                                c.get("value") and c.get("name") in target[2]
                                for c in sess.context.cookies([target[1]])
                            ):
                                return {
                                    "ok": False,
                                    "needsSignIn": True,
                                    "site": site,
                                    "error": "Sign in to this site in Accounts first.",
                                }
                            _open_composer(pg, site)
                            attached = _stage_media(pg, site, attachment)
                    if site == "youtube" and title.strip():
                        title_filled = _stage_youtube_title(pg, title)
                    if text.strip():
                        filled = _stage_draft(pg, site, text)
                else:
                    _open_composer(pg, site)
                    if text.strip():
                        filled = _stage_draft(pg, site, text)
                    if has_attachment:
                        attached = _stage_media(pg, site, attachment)
                try:
                    pg.bring_to_front()
                except Exception:
                    pass
            except Exception:
                return {"ok": False, "site": site, "error": "Check the open composer. Nothing was submitted by Creator Agent."}
            return {
                "ok": True,
                "site": site,
                "filled": filled,
                "titleFilled": title_filled,
                "attached": attached,
                "published": False,
            }
        if action == "sync_analytics":
            if from_agent or self.anonymous:
                return {"ok": False, "error": "Analytics sync must be started by the creator in Accounts."}
            raw_sites = req.get("sites")
            targets = [
                str(s or "").strip().lower()
                for s in (raw_sites if isinstance(raw_sites, list) and raw_sites else list(ANALYTICS_PAGES.keys()))
            ]
            targets = [s for s in dict.fromkeys(targets) if s in ANALYTICS_PAGES]
            if not targets:
                return {"ok": False, "error": "No supported signed-in analytics pages were requested."}
            if not any(self._storage(project_id, role).glob("*")):
                return {"ok": False, "error": "No saved browser sign-ins were found on this PC yet."}
            self._clear_stale_owner_pause(project_id, role)
            sess = self._ensure_session(project_id, role)
            captured_at = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
            show = req.get("showInPane") is True and len(targets) == 1
            read_tab = req.get("readTab")
            pause_reason = self._pause_state(project_id, role)["pause_reason"]
            if show and pause_reason not in ("", "sign_in"):
                err = ("Close or dock the open composer window before checking analytics in the pane."
                       if pause_reason == "composer" and sess.visible else "Browser under manual control.")
                return {"ok": False, "pausedByUser": True, "error": err}
            if show and sess.visible:
                return {"ok": False, "pausedByUser": True,
                        "error": "Close or dock the open browser window before checking analytics in the pane."}
            results: dict[str, Any] = {}
            for name in targets:
                site = SIGN_IN_SITES.get(name)
                if site is not None:
                    cookie_names = {c.get("name") for c in sess.context.cookies([site[1]]) if c.get("value")}
                    if not (cookie_names & site[2]):
                        results[name] = {"ok": False, "needsSignIn": True, "reason": f"Not signed in to {name}."}
                        continue
                url = ANALYTICS_PAGES[name]
                page = None
                try:
                    if show:
                        entry = sess.dashboard_tabs.get(name)
                        if read_tab is None:
                            previous = sess.active_page()
                            if entry and entry[0] in sess.pages() and _dashboard_url(name, entry[0].url):
                                page = entry[0]
                            else:
                                page = sess.new_page()
                            sess.activate(page)
                            self._set_action(key, sess, f"Checking {name} analytics")
                            page.goto(url, wait_until="domcontentloaded", timeout=25000)
                            sess.dashboard_tabs[name] = (page, time.monotonic() + 24, previous)
                            return {"ok": True, "pendingTab": sess.revision(page)["tab_id"]}
                        if (not entry or entry[0] is not sess.active_page()
                                or sess.revision(entry[0])["tab_id"] != read_tab):
                            return {"ok": False, "interrupted": True, "error": "The active dashboard changed."}
                        page, until, previous = entry
                    else:
                        page = sess.context.new_page()
                        page.goto(url, wait_until="domcontentloaded", timeout=25000)
                        until = time.monotonic() + 12
                    # Wait for the dynamic cards, without exporting raw page text.
                    figures, period, restricted = [], "", False
                    while True:
                        if not show:
                            page.wait_for_timeout(750)
                        if not _dashboard_url(name, page.url) or self._auth_page(page):
                            break
                        raw = page.inner_text("body", timeout=3500) or ""
                        if not _dashboard_url(name, page.url) or self._auth_page(page):
                            figures = []
                            break
                        figures = dashboard_figures(raw)
                        period = next((s.strip() for s in raw.splitlines() if _PERIOD.fullmatch(s.strip())), "")
                        restricted = bool(re.search(r"subscribe to (?:premium|unlock)|upgrade to premium|premium feature", raw, re.I))
                        if (len(figures) >= 3 or restricted or time.monotonic() >= until):
                            break
                        if show:
                            return {"ok": True, "pendingTab": read_tab}
                    if self._auth_page(page):
                        results[name] = {"ok": False, "needsSignIn": True, "reason": "Sign in or verify the account in Accounts."}
                    elif name == "x" and urllib.parse.urlsplit(page.url).path == "/i/premium_sign_up":
                        results[name] = {"ok": False, "restricted": True, "reason": "X redirected to Premium sign-up."}
                    elif not _dashboard_url(name, page.url) or not figures:
                        results[name] = {"ok": False, "restricted": restricted,
                            "reason": "Dashboard access is restricted." if restricted else "No readable analytics on the signed-in dashboard."}
                    else:
                        results[name] = {
                            "ok": True, "untrusted": True,
                            "title": name + " analytics",
                            "capturedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                            "lines": ([period] if period else []) + figures,
                        }
                except Exception:
                    results[name] = {"ok": False, "reason": "Could not read this page right now."}
                finally:
                    if page is not None and (not show or (name in results and not results[name].get("ok"))):
                        try:
                            if show:
                                sess.dashboard_tabs.pop(name, None)
                                if page is sess.active_page() and previous in sess.pages() and previous is not page:
                                    sess.activate(previous)
                            page.close()
                        except Exception:
                            pass
            return {"ok": True, "untrusted": True, "capturedAt": captured_at, "sites": results}
        if action == "signed_in_all":
            if not from_agent and not self.anonymous:
                self._clear_stale_owner_pause(project_id, role)
            if not any(self._storage(project_id, role).glob("*")):
                self._last_signed_in = {k: False for k in SIGN_IN_SITES}
                return {"ok": True, "sites": dict(self._last_signed_in)}
            sess = self._ensure_session(project_id, role)
            results: dict[str, bool] = {}
            for name, site in SIGN_IN_SITES.items():
                names = {c.get("name") for c in sess.context.cookies([site[1]]) if c.get("value")}
                results[name] = bool(names & site[2])
            self._last_signed_in = dict(results)
            return {"ok": True, "sites": results}
        if action == "signed_in":
            if not from_agent and not self.anonymous:
                self._clear_stale_owner_pause(project_id, role)
            site_name = str(req.get("site") or "").strip().lower()
            site = SIGN_IN_SITES.get(site_name)
            if site is None:
                return {"ok": False, "error": "Unknown site."}
            if not any(self._storage(project_id, role).glob("*")):
                self._last_signed_in[site_name] = False
                return {"ok": True, "signedIn": False}
            sess = self._ensure_session(project_id, role)
            names = {c.get("name") for c in sess.context.cookies([site[1]]) if c.get("value")}
            signed = bool(names & site[2])
            self._last_signed_in[site_name] = signed
            return {"ok": True, "signedIn": signed}
        visible_owner = next((s for s in self._sessions.values() if s.visible), None)
        if (self.grouped and visible_owner and visible_owner.key != key and not from_agent
                and action not in ("status", "tabs", "screenshot", "reset_profile")):
            return {"ok": False, "pausedByUser": True,
                    "error": f"Finish signing in via {visible_owner.role} or close the Chromium window first."}
        if action in ("set_paused", "takeover", "release_control"):
            paused = action == "takeover" or (action == "set_paused" and bool(req.get("paused")))
            sess = self._sessions.get(key)
            if not paused and sess:
                page = sess.active_page()
                if self._auth_page(page):
                    return {"ok": False, "auth_redacted": True, "error": "Finish sign-in or verification first."}
                if not is_safe_public_url(page.url, allow_blank=True)[0] or (
                        self.anonymous and page.url != "about:blank" and not resumable_url(page.url)):
                    return {"ok": False, "error": "Open a public page before releasing browser control."}
            if not paused and visible_owner:
                sess = self._ensure_session(project_id, role, visible=False)
            if paused:
                pause_file.parent.mkdir(parents=True, exist_ok=True)
                pause_file.touch()
            else:
                pause_file.unlink(missing_ok=True)
            self._set_action(key, sess, "Paused — creator in control" if paused else "Agent control resumed")
            payload = self._status_payload(key, project_id, role)
            if not paused and sess and not sess.visible:
                payload["untrusted"] = True
                payload.update(self._snapshot_data(sess))
                if not payload.get("auth_redacted"):
                    payload.update(self._preview(sess, req, output_dir))
            return payload
        if action == "reset_profile":
            if self.grouped and req.get("confirmSharedReset") is not True:
                return {"ok": False, "error": "Confirm clearing sign-ins for all projects first."}
            self._close_context()
            pdir = self.shared_root if self.grouped else self._profile_dir(project_id, role)
            if pdir.exists():
                # Windows can keep Chromium databases locked briefly after close.
                for attempt in range(7):
                    try:
                        shutil.rmtree(pdir)
                        break
                    except PermissionError:
                        if attempt == 6:
                            raise
                        time.sleep(0.05 * 2 ** attempt)
            self._set_action(key, None, "Profile reset — cookies & tabs cleared")
            return self._status_payload(key, project_id, role)
        if action == "sleep":
            sess = self._sleep(key)
            if sess is not None:
                self._set_action(key, None, "Sleeping (tabs & cookies saved)")
            return self._status_payload(key, project_id, role)

        # Enforce pause / take-control gate for agent calls!
        if from_agent and action not in ("status", "tabs") and pause_file.is_file():
            return {
                "ok": False,
                "pausedByUser": True,
                "error": "Paused — the creator currently has control of this browser. Ask them to resume agent control.",
            }

        if action == "status":
            return self._status_payload(key, project_id, role)

        if action == "pop_out":
            url = str(req.get("url") or "").strip()
            if url:
                ok, url = is_safe_public_url(url)
                if not ok:
                    return {"ok": False, "error": url}
            sess = self._ensure_session(project_id, role, visible=True, replacing_active=bool(url))
            pause_file.touch()
            if url:
                try:
                    sess.active_page().goto(url, wait_until="commit", timeout=20000)
                except Exception:
                    # Keep the visible window and manual control on a failed load.
                    self._set_action(key, sess, "Check the address in the sign-in window")
                    return self._status_payload(key, project_id, role)
            pg = sess.active_page()
            try:
                pg.bring_to_front()
            except Exception:
                pass
            self._set_action(key, sess, "Visible window open — you have control")
            return self._status_payload(key, project_id, role)

        if action == "dock":
            sess = self._ensure_session(project_id, role, visible=False)
            self._set_action(key, sess, "Docked. Resume agent when ready." if pause_file.exists() else "Returned to background mode")
            payload = self._status_payload(key, project_id, role)
            if not pause_file.exists() and sess.active_page().url.startswith(("http://", "https://")):
                try:
                    payload.update(self._capture_png(sess, output_dir, include_base64=True))
                except Exception:
                    pass
            return payload

        if action == "tabs":
            return self._status_payload(key, project_id, role)

        if (from_agent and current and action in ("click", "type", "press", "select", "hover", "scroll", "wait")
                and self._auth_redacted(current)):
            raise _Stop("Finish sign-in or verification in the browser.", needsUser=True, auth_redacted=True)

        if action == "open":
            raw_url = str(req.get("url") or "").strip()
            ok, safe_url = is_safe_public_url(raw_url)
            if not ok:
                return {"ok": False, "error": safe_url}
            sess = self._ensure_session(project_id, role, replacing_active=not req.get("newTab"))
            if req.get("newTab") and (len(sess.pages()) > 1 or sess.active_page().url != "about:blank"):
                pg = sess.new_page()
                sess.activate(pg)
            else:
                pg = sess.active_page()
            self._url_held(sess, self._drive(sess, req), safe_url)
            self._still_agent(req, pause_file)
            self._set_action(key, sess, f"Opening {urllib.parse.urlparse(safe_url).hostname or safe_url}")
            try:
                pg.goto(safe_url, wait_until="domcontentloaded", timeout=25000)
            except Exception:
                self._settle(sess)
                raise
            wait_for_content(pg)
            self._settle(sess)
            self._check_cancelled(req)
            snap = self._snapshot_data(sess)
            self._check_cancelled(req)
            shot = self._preview(sess, req, output_dir)
            self._issue(sess, from_agent)
            sess.save_tabs_meta()
            self._set_action(key, sess, f"Opened {snap['title'][:45] or 'page'}")
            return {
                "ok": True,
                "untrusted": True,
                "profileKey": key,
                "visible": sess.visible,
                "tabs": self._tabs_payload(sess),
                **snap,
                **shot,
            }

        if action == "snapshot":
            raw_url = str(req.get("url") or "").strip()
            sess = self._ensure_session(project_id, role, replacing_active=bool(raw_url))
            pg = sess.active_page()
            hosts = self._drive(sess, req)
            if raw_url:
                ok, safe_url = is_safe_public_url(raw_url)
                if not ok:
                    return {"ok": False, "error": safe_url}
                self._url_held(sess, hosts, safe_url)
                self._still_agent(req, pause_file)
                try:
                    pg.goto(safe_url, wait_until="domcontentloaded", timeout=25000)
                except Exception:
                    self._settle(sess)
                    raise
                wait_for_content(pg)
                self._settle(sess)
                sess.save_tabs_meta()
            snap = self._snapshot_data(sess)
            shot = self._preview(sess, req, output_dir)
            self._issue(sess, from_agent)
            self._set_action(key, sess, f"Snapshot ({len(snap['elements'])} controls)")
            return {
                "ok": True,
                "untrusted": True,
                "profileKey": key,
                "visible": sess.visible,
                "tabs": self._tabs_payload(sess),
                **snap,
                **shot,
            }

        if action == "screenshot":
            sess = self._ensure_session(project_id, role)
            if req.get("onlyIfAwake") and not from_agent:
                status = self._status_payload(key, project_id, role)
                return {**status, **self._pane_frame(sess, req)}
            shot = self._capture_png(sess, output_dir, include_base64=bool(req.get("includeBase64", True)))
            status = self._status_payload(key, project_id, role)
            return {**status, **shot}

        if action == "new_tab":
            sess = self._ensure_session(project_id, role)
            hosts = self._drive(sess, req)
            raw_url = str(req.get("url") or "").strip()
            safe_url = ""
            if raw_url:
                ok, safe_url = is_safe_public_url(raw_url)
                if not ok:
                    return {"ok": False, "error": safe_url}
                self._url_held(sess, hosts, safe_url)
            self._still_agent(req, pause_file)
            pg = sess.new_page()
            sess.activate(pg)
            if safe_url:
                try:
                    pg.goto(safe_url, wait_until="domcontentloaded", timeout=25000)
                except Exception:
                    self._settle(sess)
                    raise
                self._settle(sess)
            sess.save_tabs_meta()
            self._set_action(key, sess, "Opened new tab")
            return self._status_payload(key, project_id, role)

        if action == "switch_tab":
            sess = self._ensure_session(project_id, role)
            self._drive(sess, req)
            self._still_agent(req, pause_file)
            sess.epoch += 1
            pgs = sess.pages()
            idx = int(req.get("tabIndex", 0))
            if idx < 0 or idx >= len(pgs):
                return {"ok": False, "error": f"Tab index {idx} out of range (0..{len(pgs)-1})."}
            sess.activate(pgs[idx])
            try:
                pgs[idx].bring_to_front()
            except Exception:
                pass
            sess.save_tabs_meta()
            self._set_action(key, sess, f"Switched to tab {idx + 1}")
            payload = self._status_payload(key, project_id, role)
            payload.update(self._preview(sess, req, output_dir))
            return payload

        if action == "close_tab":
            sess = self._ensure_session(project_id, role)
            self._drive(sess, req)
            self._still_agent(req, pause_file)
            sess.epoch += 1
            pgs = sess.pages()
            idx = int(req.get("tabIndex", sess.active_index))
            if idx < 0 or idx >= len(pgs):
                return {"ok": False, "error": f"Tab index {idx} out of range."}
            if len(pgs) <= 1:
                pgs[0].goto("about:blank", timeout=10000)
                sess.activate(pgs[0])
            else:
                pgs[idx].close()
                sess.activate(sess.active_page())
            sess.save_tabs_meta()
            self._set_action(key, sess, "Closed tab")
            payload = self._status_payload(key, project_id, role)
            payload.update(self._preview(sess, req, output_dir))
            return payload

        # Interactive page actions
        sess = self._ensure_session(project_id, role)
        pg = sess.active_page()
        if from_agent and req.get("shared") and role == "social-manager" and action in ("click", "type", "press", "select"):
            return {"ok": False, "needsUser": True, "error": "The Social manager can read here but cannot control a signed-in browser. Prepare a private draft instead."}

        hosts = self._drive(sess, req, typing=action in ("click", "type", "press", "select", "hover"))
        self._still_agent(req, pause_file)
        if action == "click":
            if not from_agent and req.get("expectedUrl") and pg.url != req["expectedUrl"]:
                return {"ok": False, "error": "The page changed. Refresh the preview before clicking."}
            ref = str(req.get("ref") or "").strip()
            if ref:
                loc = self._locate_ref(pg, ref, sess, from_agent)
                self._judge(req, loc, hosts, pg.url, "click")
                self._still_agent(req, pause_file)
                loc.click(timeout=10000)
                self._set_action(key, sess, f"Clicked [{ref.lstrip('[]')}]")
            elif req.get("xNorm") is not None and req.get("yNorm") is not None:
                xn = max(0.0, min(1.0, float(req["xNorm"])))
                yn = max(0.0, min(1.0, float(req["yNorm"])))
                size = pg.viewport_size or {"width": VIEWPORT_W, "height": VIEWPORT_H}
                if pane and req.get("frameWidth") and (req["frameWidth"], req.get("frameHeight")) != (size["width"], size["height"]):
                    return {"ok": False, "error": "Page resized. Click again after the preview updates."}
                if from_agent:
                    return {"ok": False, "error": "Use a ref from a snapshot to click."}
                px = xn * size["width"]
                py = yn * size["height"]
                pg.mouse.click(px, py)
                self._set_action(key, sess, f"Clicked ({round(px)}, {round(py)})")
            else:
                text = str(req.get("text") or "").strip()
                if not text:
                    return {"ok": False, "error": "click requires ref (e.g. e2), text, or normalized coordinates."}
                loc = pg.get_by_text(text, exact=False).first
                if from_agent and loc.count() == 0:
                    return {"ok": False, "error": f'No visible text "{text[:40]}". Take a snapshot and use a ref.'}
                self._judge(req, loc, hosts, pg.url, "click")
                self._still_agent(req, pause_file)
                loc.click(timeout=10000)
                self._set_action(key, sess, f'Clicked "{text[:32]}"')
            pg.wait_for_timeout(45 if pane else 250)
            pg = sess.active_page()
        elif action == "type":
            ref = str(req.get("ref") or "").strip()
            text = str(req.get("text") or "")
            loc = self._locate_ref(pg, ref, sess, from_agent)
            # Decided before a single character is entered.
            self._judge(req, loc, hosts, pg.url, "type")
            if req.get("submit"):
                self._judge(req, loc, hosts, pg.url, "enter")
            self._still_agent(req, pause_file)
            loc.fill(text, timeout=10000)
            if req.get("submit"):
                self._still_agent(req, pause_file)
                loc.press("Enter")
                pg.wait_for_timeout(650)
            self._set_action(key, sess, f"Typed into [{ref.lstrip('[]')}]")
        elif action == "press":
            k = str(req.get("key") or "Enter").strip()
            text = req.get("key_text") if not from_agent else None
            keys = ("Enter", "Tab", "Escape", "ArrowDown", "ArrowUp", "ArrowLeft", "ArrowRight",
                    "PageDown", "PageUp", "Backspace", "Space")
            owner_keys = ("Delete", "Home", "End", "Shift+Tab")
            if text is not None and (not isinstance(text, str) or not 1 <= len(text) <= 8 or not text.isprintable()):
                return {"ok": False, "error": "Unsupported keyboard input."}
            if text is None and k not in keys and (from_agent or k not in owner_keys):
                return {"ok": False, "error": f"Unsupported key '{k}'."}
            if from_agent and k in ("Enter", "Space"):
                focused = pg.locator(":focus").first
                if focused.count():
                    self._judge(req, focused, hosts, pg.url, "enter" if k == "Enter" else "click")
            self._still_agent(req, pause_file)
            if text is not None:
                pg.keyboard.insert_text(text)
            else:
                pg.keyboard.press(k)
            pg.wait_for_timeout(45 if pane else 350)
            self._set_action(key, sess, "Keyboard input")
        elif action == "select":
            ref = str(req.get("ref") or "").strip()
            val = str(req.get("value") or "")
            loc = self._locate_ref(pg, ref, sess, from_agent)
            self._judge(req, loc, hosts, pg.url, "select")
            self._still_agent(req, pause_file)
            try:
                loc.select_option(label=val, timeout=8000)
            except Exception:
                loc.select_option(value=val, timeout=8000)
            pg.wait_for_timeout(250)
            self._set_action(key, sess, f"Selected '{val[:24]}' in [{ref.lstrip('[]')}]")
        elif action == "hover":
            ref = str(req.get("ref") or "").strip()
            loc = self._locate_ref(pg, ref, sess, from_agent)
            self._judge(req, loc, hosts, pg.url, "hover")
            loc.hover(timeout=8000)
            pg.wait_for_timeout(250)
            self._set_action(key, sess, f"Hovered [{ref.lstrip('[]')}]")
        elif action == "scroll":
            direction = str(req.get("direction") or "down").lower()
            if pane and req.get("expectedUrl") and pg.url != req["expectedUrl"]:
                return {"ok": False, "error": "Page changed. Scroll again after the preview updates."}
            amount = max(1 if pane else 100, min(2400, int(req.get("amount") or 560)))
            if direction == "top":
                pg.evaluate("window.scrollTo(0, 0)")
            elif direction == "bottom":
                pg.evaluate("window.scrollTo(0, document.documentElement.scrollHeight)")
            elif direction == "up":
                pg.evaluate(f"window.scrollBy(0, -{amount})")
            else:
                pg.evaluate(f"window.scrollBy(0, {amount})")
            self._set_action(key, sess, f"Scrolled {direction}")
            if pane:
                # Wheel gestures need the new pixels, not a full DOM crawl or a PNG export.
                return {"ok": True, "url": pg.url, **self._pane_frame(sess, req)}
            pg.wait_for_timeout(250)
        elif action == "back":
            pg.go_back(wait_until="domcontentloaded", timeout=15000)
            self._set_action(key, sess, "Went back")
        elif action == "forward":
            pg.go_forward(wait_until="domcontentloaded", timeout=15000)
            self._set_action(key, sess, "Went forward")
        elif action == "reload":
            pg.reload(wait_until="domcontentloaded", timeout=20000)
            sess._moved(pg)
            self._set_action(key, sess, "Reloaded page")
        elif action == "wait":
            wait_ms = max(100, min(10000, int(req.get("waitMs") or 1000)))
            wait_text = str(req.get("text") or "").strip()
            # Waits in short steps so the creator taking over ends it at once.
            until = time.monotonic() + wait_ms / 1000
            target = pg.get_by_text(wait_text, exact=False).first if wait_text else None
            while True:
                self._still_agent(req, pause_file)
                if target is not None and target.count() and target.is_visible():
                    break
                left = until - time.monotonic()
                if left <= 0:
                    if target is not None:
                        raise TimeoutError(f'"{wait_text[:40]}" did not appear.')
                    break
                pg.wait_for_timeout(min(100, max(1, int(left * 1000))))
            self._set_action(key, sess, "Waited for page update")
        else:
            return {"ok": False, "error": f"Unknown browser action: {action}"}

        self._settle(sess)
        self._check_cancelled(req)
        sess.save_tabs_meta()
        snap = self._snapshot_data(sess)
        shot = self._preview(sess, req, output_dir)
        self._issue(sess, from_agent)
        return {
            "ok": True,
            "untrusted": True,
            "profileKey": key,
            "visible": sess.visible,
            "tabs": self._tabs_payload(sess),
            "lastAction": sess.last_action,
            **snap,
            **shot,
        }


def watch_windows_quit(manager: BrowserManager, server: ThreadingHTTPServer) -> None:
    """Allow tray Quit to flush profiles before Windows closes the app's job."""
    name = os.environ.pop("CREATOR_BROWSER_EXIT_EVENT", "")
    if os.name != "nt" or not re.fullmatch(r"Local\\CreatorAgent_Browser_[0-9a-f]{32}", name):
        return
    import ctypes
    from ctypes import wintypes

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateEventW.argtypes = (wintypes.LPVOID, wintypes.BOOL, wintypes.BOOL, wintypes.LPCWSTR)
    kernel.CreateEventW.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
    kernel.SetEvent.argtypes = (wintypes.HANDLE,)
    request = kernel.CreateEventW(None, True, False, name)
    finished = kernel.CreateEventW(None, True, False, name + "_Done")
    if not request or not finished:
        return

    def wait_for_quit():
        # These handles belong to this one daemon process for its lifetime.
        if kernel.WaitForSingleObject(request, 0xFFFFFFFF) == 0:
            manager.shutdown()
            kernel.SetEvent(finished)
            server.shutdown()

    threading.Thread(target=wait_for_quit, name="browser-tray-quit", daemon=True).start()


def main() -> None:
    token = (os.environ.pop("CREATOR_BROWSER_TOKEN", "") or "").strip()
    data_dir = Path(os.environ.get("CREATOR_BROWSER_DATA_DIR") or "").resolve()
    if not token:
        sys.stderr.write("CREATOR_BROWSER_TOKEN is required.\n")
        sys.exit(2)
    if not str(data_dir):
        sys.stderr.write("CREATOR_BROWSER_DATA_DIR is required.\n")
        sys.exit(2)
    max_active = int(os.environ.get("CREATOR_BROWSER_MAX_ACTIVE") or DEFAULT_MAX_ACTIVE)
    manager = BrowserManager(data_dir, max_active=max_active)
    manager.start()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            return

        def _send(self, code: int, body: dict[str, Any]) -> None:
            raw = json.dumps(body).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _authorized(self) -> bool:
            if self.headers.get("Origin"):
                return False
            auth = self.headers.get("Authorization") or ""
            if not auth.startswith("Bearer "):
                return False
            return hmac.compare_digest(auth[7:].strip(), token)

        def do_GET(self) -> None:
            if self.path == "/health":
                if not self._authorized():
                    self._send(401, {"ok": False, "error": "Unauthorized"})
                    return
                self._send(200, manager.dispatch({"action": "health"}, timeout=10.0))
                return
            self._send(404, {"ok": False, "error": "Not found"})

        def do_POST(self) -> None:
            if not self._authorized():
                self._send(401, {"ok": False, "error": "Unauthorized"})
                return
            if self.path == "/shutdown":
                result = manager.shutdown()
                try:
                    self._send(200, result)
                finally:
                    threading.Thread(target=server.shutdown, daemon=True).start()
                return
            if self.path != "/v1/browser":
                self._send(404, {"ok": False, "error": "Not found"})
                return
            try:
                length = int(self.headers.get("Content-Length") or "0")
                if length <= 0 or length > 262144:
                    self._send(400, {"ok": False, "error": "Invalid payload size"})
                    return
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
                if not isinstance(payload, dict):
                    self._send(400, {"ok": False, "error": "Expected JSON object"})
                    return
            except Exception:
                self._send(400, {"ok": False, "error": "Malformed JSON"})
                return
            res = manager.dispatch(payload)
            self._send(200 if res.get("ok") else 400, res)

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    watch_windows_quit(manager, server)
    port = server.server_address[1]
    print(json.dumps({"ready": True, "port": port}), flush=True)

    def _stop(_sig: int, _frame: Any) -> None:
        manager.shutdown()
        threading.Thread(target=server.shutdown, daemon=True).start()

    try:
        signal.signal(signal.SIGTERM, _stop)
        signal.signal(signal.SIGINT, _stop)
    except Exception:
        pass

    try:
        server.serve_forever()
    finally:
        manager.shutdown()


if __name__ == "__main__":
    main()
