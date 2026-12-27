#!/usr/bin/env python3
"""Creator Agent per-project, per-agent persistent local browser daemon.

Runs strictly on loopback (127.0.0.1:<ephemeral-port>) with a bearer token passed
ONLY via environment variable CREATOR_BROWSER_TOKEN (never written to disk).

Design invariants:
- True per-(projectId, role) persistent Chromium profiles stored under
  <dataDir>/browser-profiles/<projectId>/<role>/ (separate cookies/storage/tabs).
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
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

VIEWPORT_W = 1280
VIEWPORT_H = 800
MAX_ELEMENTS = 140
MAX_CONSOLE_ERRORS = 20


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
}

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
      if (el.type === 'password' || el.autocomplete === 'one-time-code') {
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

  const lower = (document.title + ' ' + bodyText.slice(0, 2200)).toLowerCase();
  const hasPassword = !!document.querySelector('input[type="password"]');
  const hasCaptcha =
    !!document.querySelector('iframe[src*="recaptcha"], iframe[src*="hcaptcha"], iframe[src*="turnstile"], .g-recaptcha, .h-captcha, .cf-turnstile') ||
    /verify you are human|are you a robot|security check|captcha|checking your browser|two-factor|2-step verification/.test(lower);

  let blockerReason = '';
  if (hasCaptcha) {
    blockerReason = 'Human verification or CAPTCHA detected — click Pop out window to complete it yourself.';
  } else if (hasPassword && /sign in|log in|login|password|authenticate/.test(lower)) {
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


def is_public_action(label: str) -> bool:
    """True for a control that acts on the outside world. Reading and searching are not."""
    return bool(PUBLIC_ACTION.match(re.sub(r"\s+", " ", label or "")[:120]))


def resumable_url(url: str) -> str:
    """Skip credentials, fragments and common single-use login links."""
    try:
        parts = urllib.parse.urlsplit(url)
        if parts.scheme not in ("http", "https") or not parts.hostname or parts.username is not None:
            return ""
        if re.search(r"/(?:oauth2?|callback|magic-link|reset-password)(?:/|$)", parts.path, re.I):
            return ""
        if any(re.search(r"token|secret|password|credential|signature|^(code|key|state|otp|sig|session|ticket|auth|samlresponse)$", k, re.I)
               for k, _ in urllib.parse.parse_qsl(parts.query, keep_blank_values=True)):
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

    def pages(self) -> list[Any]:
        self._owned = [p for p in self._owned if not p.is_closed()]
        return self._owned

    def claim(self, pg, *, activate=True):
        if pg not in self._owned:
            self._owned.append(pg)
            self._attach_listeners(pg)
            pg.on("popup", lambda popup: self.claim(popup))
        if activate:
            self.active_index = self._owned.index(pg)
        return pg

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
                if msg.type == "error":
                    self.console_errors.append(str(msg.text)[:240])
                    if len(self.console_errors) > MAX_CONSOLE_ERRORS:
                        del self.console_errors[:-MAX_CONSOLE_ERRORS]
            except Exception:
                pass

        def on_pageerror(err: Any) -> None:
            try:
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
        if req.get("shared") is True:
            # A single persistent Chromium context owns account storage.
            # Project/role identifies only its tab group, never a cookie export.
            identity = ("@shared", "@shared")
        with self._changed:
            while True:
                if self._stop.is_set() or self._draining:
                    return {"ok": False, "error": "Browser service is stopping."}
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return {"ok": False, "error": "Browser busy. Action did not start."}
                worker = self._workers.get(identity)
                if worker is not None:
                    if not worker.closing:
                        break
                elif action in ("status", "tabs", "sleep") or req.get("onlyIfAwake"):
                    # A passive inspection must never wake or evict a profile.
                    reader = _ProfileWorker(self.data_dir, identity)
                    try:
                        return {**reader._handle({**req, "action": "status"}), **self._counts()}
                    finally:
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

            worker.pending += 1
            future = worker.executor.submit(worker.execute, req, deadline)
            future.add_done_callback(lambda done: self._completed(worker, done))
        try:
            result = future.result(timeout=max(0, deadline - time.monotonic()))
        except concurrent.futures.TimeoutError:
            if future.cancel():
                return {"ok": False, "error": "Queue timed out. Action did not start."}
            return {"ok": False, "error": "Browser timed out. Check the page before retrying.",
                    "outcomeUnknown": True}
        with self._changed:
            return {**result, **self._counts()}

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
        self.shared_root = data_dir / "shared-browser"
        self.data_dir = data_dir
        self.profiles_root = ((self.shared_root / "tabs") if self.shared else
                              (data_dir / "browser-profiles")).resolve()
        self.executor = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="browser")
        self.pending = 0
        self.closing = False
        self.last_used = time.monotonic()
        self._playwright = None
        self._sessions: dict[str, _ProfileSession] = {}
        self._last_actions: dict[str, tuple[str, float]] = {}

    def _storage(self, project_id: str, role: str) -> Path:
        return self.shared_root / "site-data" if self.shared else self._profile_dir(project_id, role)

    def _sign_in_open(self, project_id: str, role: str) -> bool:
        """Whether the creator's sign-in window is open. Agents resume once it closes."""
        name = str(self._storage(project_id, role))
        with _SIGN_IN_LOCK:
            proc, resume = _SIGN_IN_WINDOWS.get(name) or (None, None)
            if proc is None:
                return False
            if proc.poll() is None:
                return True
            del _SIGN_IN_WINDOWS[name]
        # A pause the creator set before signing in stays until they resume.
        if resume is not None:
            resume.unlink(missing_ok=True)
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

    def execute(self, req, deadline):
        if self.closing or time.monotonic() >= deadline:
            return {"ok": False, "error": "Browser request expired before starting."}
        try:
            for key, session in list(self._sessions.items()):
                if session.closed:
                    del self._sessions[key]
            key = _profile_key(req["projectId"], req["role"])
            if req.get("onlyIfAwake") and key not in self._sessions:
                req = {**req, "action": "status"}
            result = self._handle(req)
            if result.get("ok") and key in self._sessions:
                sess = self._sessions[key]
                result.update(awake=True, hasSavedProfile=True, lastAction=sess.last_action,
                              pausedByUser=self._pause_file(sess.profile_dir).is_file())
            return result
        except Exception as exc:
            # Never repeat a click, upload or submission after a disconnected browser.
            for key, session in list(self._sessions.items()):
                browser = session.context.browser
                if session.closed or (browser is not None and not browser.is_connected()):
                    self._sessions.pop(key)
                    session.close()
            return {"ok": False, "error": f"Browser error: {str(exc)[:300]}"}

    def _pause_file(self, directory):
        return (self.shared_root if self.shared else directory) / "ca_paused"

    def _sleep(self, key):
        sess = self._sessions.pop(key, None)
        if sess is not None:
            sess.close(tabs_only=bool(self._sessions))
        return sess

    def _close_context(self):
        # Checkpoint every tab group before closing the shared context once.
        for key in list(self._sessions):
            self._sleep(key)

    def _profile_dir(self, project_id: str, role: str) -> Path:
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

    def _install_route_guard(self, context: Any) -> None:
        def guard(route: Any) -> None:
            try:
                req = route.request
                if req.is_navigation_request():
                    u = req.url or ""
                    if u != "about:blank":
                        ok, _ = is_safe_public_url(u, allow_blank=True)
                        if not ok:
                            route.abort("blockedbyclient")
                            return
                route.continue_()
            except Exception:
                try:
                    route.abort("blockedbyclient")
                except Exception:
                    pass

        context.route("**/*", guard)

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
        profile_dir.mkdir(parents=True, exist_ok=True)
        if self.shared and other:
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
            sess.active_index = active
            pg = sess.active_page()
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
            out.append({
                "index": idx,
                "active": idx == sess.active_index,
                "title": (title or url or "New tab")[:100],
                "url": url,
            })
        return out

    def _capture_png(self, sess: _ProfileSession, output_dir: str | None = None, *, include_base64: bool = True) -> dict[str, Any]:
        pg = sess.active_page()
        out_root = Path(output_dir).resolve() if output_dir else (self.data_dir / "Outputs" / _safe_segment(sess.project_id, "general"))
        browser_out = out_root / "browser"
        browser_out.mkdir(parents=True, exist_ok=True)
        fname = f"{_safe_segment(sess.role, 'agent')}-latest.png"
        png_path = browser_out / fname
        raw = pg.screenshot(type="png", full_page=False, timeout=8000,
                            mask=[pg.locator('input[type="password"],input[autocomplete="one-time-code"]')])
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
        if sess.visible or self._pause_file(sess.profile_dir).exists():
            return {}
        pg = sess.active_page()
        width, height = req.get("paneWidth"), req.get("paneHeight")
        if isinstance(width, int) and isinstance(height, int):
            size = {"width": max(360, min(1920, width)), "height": max(240, min(1440, height))}
            if pg.viewport_size != size:
                pg.set_viewport_size(size)
        size = pg.viewport_size or {"width": VIEWPORT_W, "height": VIEWPORT_H}
        raw = pg.screenshot(type="jpeg", quality=80, timeout=3500,
                            mask=[pg.locator('input[type="password"],input[autocomplete="one-time-code"]')])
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
        if not req.get("screenshot", True) or self._pause_file(sess.profile_dir).exists():
            return {}
        try:
            if req.get("pane") and not req.get("fromAgent"):
                return self._pane_frame(sess, req)
            return self._capture_png(sess, output_dir,
                                     include_base64=bool(req.get("includeBase64", not req.get("fromAgent"))))
        except Exception:
            return {}

    def _snapshot_data(self, sess: _ProfileSession) -> dict[str, Any]:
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

    def _held(self, loc: Any) -> bool:
        return is_public_action(loc.evaluate(
            "e => { const b = e.closest('button,a,[role=button],input') || e;"
            " return b.getAttribute('aria-label') || b.innerText || b.value || ''; }"))

    def _form_held(self, loc: Any) -> bool:
        """Enter submits a form through its button, so the button decides."""
        return any(is_public_action(label) for label in loc.evaluate(
            "e => { const f = e.form || e.closest('form'); return f ? [...f.querySelectorAll('button,input[type=submit]')]"
            ".map(b => b.getAttribute('aria-label') || b.innerText || b.value || '') : []; }"))

    def _locate_ref(self, pg: Any, ref: str) -> Any:
        cleaned = (ref or "").strip().lstrip("[]")
        if not re.match(r"^e\d+$", cleaned):
            raise ValueError(f"Invalid element ref '{ref}'. Call snapshot first and pass refs like e1, e2.")
        loc = pg.locator(f'[data-ca-ref="{cleaned}"]').first
        if loc.count() == 0:
            raise LookupError(f"Ref [{cleaned}] is stale or missing. Call snapshot to refresh refs.")
        return loc

    def _handle(self, req: dict[str, Any]) -> dict[str, Any]:
        action = str(req.get("action") or "").strip().lower()
        project_id = str(req.get("projectId") or "home").strip()
        role = str(req.get("role") or "creator-manager").strip()
        from_agent = bool(req.get("fromAgent", False))
        pane = req.get("pane") is True and not from_agent
        output_dir = req.get("outputDir")
        key = _profile_key(project_id, role)

        pause_file = self._pause_file(self._profile_dir(project_id, role))
        if from_agent and action in ("set_paused", "reset_profile", "sleep", "sleep_all", "pop_out", "dock", "sign_in"):
            return {
                "ok": False,
                "error": f"Action '{action}' requires direct user control in the Browser tab.",
            }
        if self._sign_in_open(project_id, role):
            if action in ("status", "tabs", "screenshot", "signed_in"):
                return {**self._status_payload(key, project_id, role), "signInOpen": True, "visible": True,
                        "pausedByUser": True, "lastAction": "Sign-in window open"}
            return {"ok": False, "pausedByUser": True, "signInOpen": True,
                    "error": "The creator is signing in. Close the sign-in window to continue."}
        if action == "sign_in":
            site = SIGN_IN_SITES.get(str(req.get("site") or "").strip().lower())
            ok, url = is_safe_public_url(site[0] if site else str(req.get("url") or ""))
            if not ok:
                return {"ok": False, "error": url}
            exe = find_chromium_exe(require_gui=True)
            if not exe:
                return {"ok": False, "error": "The browser that comes with Creator Agent is missing. Reinstall the app."}
            self._close_context()
            storage = self._storage(project_id, role)
            storage.mkdir(parents=True, exist_ok=True)
            pause_file.parent.mkdir(parents=True, exist_ok=True)
            resume = None if pause_file.exists() else pause_file
            pause_file.touch()
            try:
                proc = subprocess.Popen([exe, f"--user-data-dir={storage}", "--no-first-run",
                                         "--no-default-browser-check", "--password-store=basic", "--new-window", url])
            except OSError as exc:
                if resume is not None:
                    resume.unlink(missing_ok=True)
                return {"ok": False, "error": f"The sign-in window could not open: {str(exc)[:200]}"}
            with _SIGN_IN_LOCK:
                _SIGN_IN_WINDOWS[str(storage)] = (proc, resume)
            self._set_action(key, None, "Sign-in window open")
            return {**self._status_payload(key, project_id, role), "signInOpen": True, "visible": True,
                    "pausedByUser": True}
        if action == "signed_in":
            site = SIGN_IN_SITES.get(str(req.get("site") or "").strip().lower())
            if site is None:
                return {"ok": False, "error": "Unknown site."}
            if not any(self._storage(project_id, role).glob("*")):
                return {"ok": True, "signedIn": False}
            sess = self._ensure_session(project_id, role)
            names = {c.get("name") for c in sess.context.cookies([site[1]]) if c.get("value")}
            return {"ok": True, "signedIn": bool(names & site[2])}
        visible_owner = next((s for s in self._sessions.values() if s.visible), None)
        if (self.shared and visible_owner and visible_owner.key != key and not from_agent
                and action not in ("status", "tabs", "screenshot", "reset_profile")):
            return {"ok": False, "pausedByUser": True,
                    "error": f"Finish signing in via {visible_owner.role} or close the Chromium window first."}
        if action == "set_paused":
            paused = bool(req.get("paused", False))
            if not paused and visible_owner:
                self._ensure_session(project_id, role, visible=False)
            if paused:
                pause_file.parent.mkdir(parents=True, exist_ok=True)
                pause_file.touch()
            else:
                pause_file.unlink(missing_ok=True)
            sess = self._sessions.get(key)
            self._set_action(key, sess, "Paused — creator in control" if paused else "Agent control resumed")
            payload = self._status_payload(key, project_id, role)
            if not paused and sess and not sess.visible:
                payload.update(self._preview(sess, req, output_dir))
            return payload
        if action == "reset_profile":
            if self.shared and req.get("confirmSharedReset") is not True:
                return {"ok": False, "error": "Confirm clearing sign-ins for all projects first."}
            self._close_context()
            pdir = self.shared_root if self.shared else self._profile_dir(project_id, role)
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
        if from_agent and pause_file.is_file():
            return {
                "ok": False,
                "pausedByUser": True,
                "error": "Paused — the creator currently has control of this browser. Ask them to resume agent control.",
            }

        if action == "status" or (action == "screenshot" and pause_file.exists()):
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

        if action == "open":
            raw_url = str(req.get("url") or "").strip()
            ok, safe_url = is_safe_public_url(raw_url)
            if not ok:
                return {"ok": False, "error": safe_url}
            sess = self._ensure_session(project_id, role, replacing_active=not req.get("newTab"))
            if req.get("newTab") and (len(sess.pages()) > 1 or sess.active_page().url != "about:blank"):
                pg = sess.new_page()
                sess.active_index = len(sess.pages()) - 1
            else:
                pg = sess.active_page()
            self._set_action(key, sess, f"Opening {urllib.parse.urlparse(safe_url).hostname or safe_url}")
            pg.goto(safe_url, wait_until="domcontentloaded", timeout=25000)
            wait_for_content(pg)
            snap = self._snapshot_data(sess)
            shot = self._preview(sess, req, output_dir)
            sess.save_tabs_meta()
            self._set_action(key, sess, f"Opened {snap['title'][:45] or safe_url[:45]}")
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
            if raw_url:
                ok, safe_url = is_safe_public_url(raw_url)
                if not ok:
                    return {"ok": False, "error": safe_url}
                pg.goto(safe_url, wait_until="domcontentloaded", timeout=25000)
                wait_for_content(pg)
                sess.save_tabs_meta()
            snap = self._snapshot_data(sess)
            shot = self._preview(sess, req, output_dir)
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
            pg = sess.new_page()
            sess.active_index = len(sess.pages()) - 1
            raw_url = str(req.get("url") or "").strip()
            if raw_url:
                ok, safe_url = is_safe_public_url(raw_url)
                if not ok:
                    return {"ok": False, "error": safe_url}
                pg.goto(safe_url, wait_until="domcontentloaded", timeout=25000)
            sess.save_tabs_meta()
            self._set_action(key, sess, "Opened new tab")
            return self._status_payload(key, project_id, role)

        if action == "switch_tab":
            sess = self._ensure_session(project_id, role)
            pgs = sess.pages()
            idx = int(req.get("tabIndex", 0))
            if idx < 0 or idx >= len(pgs):
                return {"ok": False, "error": f"Tab index {idx} out of range (0..{len(pgs)-1})."}
            sess.active_index = idx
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
            pgs = sess.pages()
            idx = int(req.get("tabIndex", sess.active_index))
            if idx < 0 or idx >= len(pgs):
                return {"ok": False, "error": f"Tab index {idx} out of range."}
            if len(pgs) <= 1:
                pgs[0].goto("about:blank", timeout=10000)
                sess.active_index = 0
            else:
                pgs[idx].close()
                sess.active_index = min(sess.active_index - int(idx < sess.active_index), max(0, len(sess.pages()) - 1))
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

        if action == "click":
            if not from_agent and req.get("expectedUrl") and pg.url != req["expectedUrl"]:
                return {"ok": False, "error": "The page changed. Refresh the preview before clicking."}
            ref = str(req.get("ref") or "").strip()
            if ref:
                loc = self._locate_ref(pg, ref)
                if from_agent and self._held(loc):
                    return {"ok": False, "needsUser": True, "error": HELD}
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
                if from_agent and self._held(loc):
                    return {"ok": False, "needsUser": True, "error": HELD}
                loc.click(timeout=10000)
                self._set_action(key, sess, f'Clicked "{text[:32]}"')
            pg.wait_for_timeout(45 if pane else 250)
            pg = sess.active_page()
        elif action == "type":
            ref = str(req.get("ref") or "").strip()
            text = str(req.get("text") or "")
            loc = self._locate_ref(pg, ref)
            loc.fill(text, timeout=10000)
            if req.get("submit"):
                if from_agent and self._form_held(loc):
                    return {"ok": False, "needsUser": True, "error": HELD}
                loc.press("Enter")
                pg.wait_for_timeout(650)
            self._set_action(key, sess, f"Typed into [{ref.lstrip('[]')}]")
        elif action == "press":
            k = str(req.get("key") or "Enter").strip()
            if k not in ("Enter", "Tab", "Escape", "ArrowDown", "ArrowUp", "ArrowLeft", "ArrowRight", "PageDown", "PageUp", "Backspace", "Space"):
                return {"ok": False, "error": f"Unsupported key '{k}'."}
            if from_agent and k in ("Enter", "Space"):
                focused = pg.locator(":focus").first
                if focused.count() and (self._held(focused) or self._form_held(focused)):
                    return {"ok": False, "needsUser": True, "error": HELD}
            pg.keyboard.press(k)
            pg.wait_for_timeout(350)
            self._set_action(key, sess, f"Pressed {k}")
        elif action == "select":
            ref = str(req.get("ref") or "").strip()
            val = str(req.get("value") or "")
            loc = self._locate_ref(pg, ref)
            try:
                loc.select_option(label=val, timeout=8000)
            except Exception:
                loc.select_option(value=val, timeout=8000)
            self._set_action(key, sess, f"Selected '{val[:24]}' in [{ref.lstrip('[]')}]")
        elif action == "hover":
            ref = str(req.get("ref") or "").strip()
            loc = self._locate_ref(pg, ref)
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
            self._set_action(key, sess, "Reloaded page")
        elif action == "wait":
            wait_ms = max(100, min(10000, int(req.get("waitMs") or 1000)))
            wait_text = str(req.get("text") or "").strip()
            if wait_text:
                pg.get_by_text(wait_text, exact=False).first.wait_for(state="visible", timeout=wait_ms)
            else:
                pg.wait_for_timeout(wait_ms)
            self._set_action(key, sess, "Waited for page update")
        else:
            return {"ok": False, "error": f"Unknown browser action: {action}"}

        sess.save_tabs_meta()
        snap = self._snapshot_data(sess)
        shot = self._preview(sess, req, output_dir)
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
