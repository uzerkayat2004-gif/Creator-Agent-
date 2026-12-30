"""Run with python test/browser_service_test.py -v. No live accounts or network required."""
import base64
import concurrent.futures
import http.client
import http.server
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
import uuid
from unittest.mock import Mock, patch


def enter(case, cm):
    value = cm.__enter__()
    case.addCleanup(cm.__exit__, None, None, None)
    return value


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "toolkit"))
import browser_service as b


def sign_in_dns():
    return patch.object(b.socket, "getaddrinfo", return_value=[
        (b.socket.AF_INET, b.socket.SOCK_STREAM, 6, "", ("162.159.140.229", 0)),
    ])


class Addresses(unittest.TestCase):
    def test_a_site_reached_through_a_translated_address_opens_and_a_local_one_does_not(self):
        import ipaddress
        for text, blocked in (("64:ff9b::ac42:e3", False), ("162.159.140.229", False),
                              ("64:ff9b::c0a8:1", True), ("64:ff9b::7f00:1", True),
                              ("::ffff:10.0.0.1", True), ("::ffff:8.8.8.8", False),
                              ("::1", True), ("192.168.1.1", True), ("fe80::1", True)):
            self.assertEqual(b._is_blocked_ip(ipaddress.ip_address(text)), blocked, text)
        answer = [(0, 0, 0, "", ("64:ff9b::ac42:e3", 0, 0, 0)), (0, 0, 0, "", ("162.159.140.229", 0))]
        with patch.object(b.socket, "getaddrinfo", return_value=answer):
            self.assertTrue(b.is_safe_public_url("https://x.com/home")[0])


class Scheduler(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.manager = b.BrowserManager(self.root, max_active=2)
        self.addCleanup(self.manager.shutdown)

    def test_private_browser_routing_does_not_reuse_existing_profiles(self):
        owner = self.root / "shared-browser" / "site-data"
        owner.mkdir(parents=True)
        (owner / "ca_paused").touch()
        calls = []

        def inspect(worker, req):
            storage = worker._storage(req["projectId"], req["role"])
            calls.append((worker, req, storage))
            return {"ok": True}

        with patch.object(b._ProfileWorker, "_handle", inspect):
            for flags in ({}, {"actor_role": "researcher"}, {"anonymous": True},
                          {"actor": "agent", "profile_key": "verified", "storage_dir": str(owner)},
                          {"actor": "worker", "profile": str(owner)}, {"actor": "owner", "fromAgent": True}):
                result = self.manager.dispatch({"action": "open", "shared": True, **flags})
                self.assertTrue(result["ok"])
        self.assertTrue(calls[0][0].shared)
        self.assertEqual(calls[0][2], owner)
        for worker, request, storage in calls[1:]:
            self.assertTrue(worker.anonymous)
            self.assertFalse(request["shared"])
            self.assertTrue(request["isolated"])
            self.assertNotEqual(storage, owner)
            self.assertFalse((storage / "ca_paused").exists())
        self.manager.shutdown()
        self.assertFalse(calls[1][2].exists())
        self.assertTrue((owner / "ca_paused").exists())

    def test_account_storage_wire_paths_and_anonymous_override(self):
        account = {"storageKind": "connectionDedicated", "storageKey": "acct_key",
                   "storagePath": "account-profiles/0123456789abcdef/acct_key",
                   "connectionId": "connection", "provider": "youtube", "expectedChannelId": "channel",
                   "revocationGeneration": 2, "lockId": "lock_acct_key", "tabGroupWorkspaceId": "project",
                   "tabGroupRole": "producer"}
        captured = []

        def observe(worker, req):
            captured.append((worker.identity, req.copy(), worker._storage(req["projectId"], req["role"])))
            return {"ok": True}

        with patch.object(b._ProfileWorker, "_handle", observe):
            run = lambda **kwargs: self.manager.dispatch({"action": "status", **kwargs})
            self.assertTrue(run(**account)["ok"])
            self.assertTrue(run(storageKind="legacyShared", storageKey="legacy_shared",
                                storagePath="shared-browser/site-data")["ok"])
            self.assertTrue(run(storageKind="legacyWorkspaceRole", storageKey="legacy",
                                storagePath="browser-profiles/project/producer", projectId="project",
                                role="producer")["ok"])
            for invalid in ("../account-profiles/acct_key", "/account-profiles/0123456789abcdef/acct_key",
                            "C:\\account-profiles\\0123456789abcdef\\acct_key",
                            ".config/chromium/Default", "account-profiles/0123456789abcdef/other"):
                self.assertFalse(run(**{**account, "storagePath": invalid})["ok"])
            self.assertTrue(run(**account, actor="agent", projectId="public")["ok"])
            self.assertTrue(run(**account, anonymous=True)["ok"])
        self.assertEqual(captured[0][2], self.root / account["storagePath"])
        self.assertEqual(captured[0][1]["projectId"], "project")
        self.assertEqual(captured[0][1]["role"], "producer")
        self.assertEqual(captured[1][2], self.root / "shared-browser" / "site-data")
        self.assertEqual(captured[2][2], self.root / "browser-profiles" / "project" / "producer")
        for identity, req, storage in captured[3:]:
            self.assertTrue(identity[0].startswith("@anonymous/"))
            self.assertNotIn("connectionId", req)
            self.assertFalse(storage.is_relative_to(self.root))

    def test_takeover_cancels_queued_work_and_release_is_explicit(self):
        began, queued = threading.Event(), threading.Event()
        target = {"projectId": "p", "role": "producer"}
        run = self.manager.dispatch
        real = b._ProfileWorker._handle

        def handle(worker, req):
            if req["action"] == "wait":
                began.set()
                while req["_control"] == worker.control:
                    time.sleep(0.005)
                worker._check_cancelled(req)
            if req["action"] == "click":
                self.fail("Cancelled input ran")
            return real(worker, req)

        with patch.object(b._ProfileWorker, "_handle", handle), concurrent.futures.ThreadPoolExecutor(2) as pool:
            running = pool.submit(run, {**target, "action": "wait", "actor": "agent"})
            self.assertTrue(began.wait(2))
            worker = self.manager._workers[("@anonymous/p", "producer")]
            submit = worker.executor.submit

            def track(fn, *args):
                result = submit(fn, *args)
                if args and args[0]["action"] == "click":
                    queued.set()
                return result

            with patch.object(worker.executor, "submit", track):
                pending = pool.submit(run, {**target, "action": "click", "actor": "agent"})
                self.assertTrue(queued.wait(2))
                result = run({**target, "action": "takeover"})
                self.assertEqual((result["paused"], result["pause_reason"]), (True, "takeover"))
                for action in (running, pending):
                    self.assertTrue(action.result(timeout=2)["staleSnapshot"])
            self.assertTrue(run({**target, "action": "status", "actor": "agent"})["paused"])
            self.assertFalse(run({**target, "action": "release_control"})["paused"])
            self.assertFalse(run({**target, "action": "status", "actor": "agent"})["paused"])

    def test_cancel_request_is_scoped_and_can_arrive_before_work(self):
        request = {"actor": "agent", "request_id": "a" * 64}
        self.assertTrue(self.manager.dispatch({**request, "action": "cancel_request"})["ok"])
        with patch.object(b._ProfileWorker, "_handle", return_value={"ok": True}) as handle:
            cancelled = self.manager.dispatch({**request, "action": "open"})
            self.assertTrue(cancelled["cancelled"])
            handle.assert_not_called()
            self.assertTrue(self.manager.dispatch({**request, "action": "open", "projectId": "other"})["ok"])

    def test_tab_revision_and_redaction(self):
        worker = b._ProfileWorker(self.root, ("@anonymous/p", "producer"))
        self.addCleanup(worker._close_all)
        self.addCleanup(worker.executor.shutdown)
        profile = worker._profile_dir("p", "producer")
        req = {"action": "status", "projectId": "p", "role": "producer", "fromAgent": True}
        key = b._profile_key("p", "producer")
        context, first, second = Mock(), Mock(), Mock()
        for page in (first, second):
            page.url = "https://example.test/article?utm_medium=x&v=1#latest"
            page.is_closed.return_value = False
            page.title.return_value = "Article"
            page.evaluate.return_value = False
        session = b._ProfileSession(key, "p", "producer", profile, context, visible=False)
        session.claim(first)
        worker._sessions[key] = session
        execute = lambda **fields: worker.execute({**req, **fields}, time.monotonic() + 2)
        before = execute()
        self.assertEqual(before["clean_url"], "https://example.test/article?v=1")
        session.claim(second)
        after = execute()
        self.assertNotEqual(before["tab_id"], after["tab_id"])
        self.assertGreater(after["page_generation"], before["page_generation"])
        self.assertTrue(execute(action="click", expected_tab_id=before["tab_id"])["staleSnapshot"])
        self.assertTrue(execute(action="click", expected_generation=before["page_generation"])["staleSnapshot"])
        session._navigated(second)
        self.assertGreater(execute()["page_generation"], after["page_generation"])
        second.evaluate.return_value = True
        second.title.return_value = "synthetic private title"
        session.console_errors.append("synthetic private diagnostic")
        result = execute(action="screenshot", onlyIfAwake=True)
        self.assertTrue(result["auth_redacted"])
        self.assertEqual(result["tabs"], [])
        self.assertEqual(result["consoleErrors"], [])
        self.assertNotIn("synthetic private", json.dumps(result))
        second.screenshot.assert_not_called()
        self.assertTrue(execute(action="press", key="Enter")["needsUser"])

    def test_native_sign_in_remains_paused_after_close(self):
        window = Mock()
        window.poll.return_value = None
        with sign_in_dns(), patch.object(b, "find_chromium_exe", return_value="/fixture/chrome"), patch.object(
                b.subprocess, "Popen", return_value=window):
            opened = self.manager.dispatch({"action": "sign_in", "site": "x"})
        self.assertTrue(opened["signInOpen"])
        self.assertTrue(opened["auth_redacted"])
        self.assertFalse(self.manager.dispatch({"action": "release_control"})["ok"])
        window.poll.return_value = 0
        closed = self.manager.dispatch({"action": "status"})
        self.assertEqual((closed["paused"], closed["pause_reason"]), (True, "sign_in"))
        self.assertTrue(closed["auth_redacted"])
        self.assertFalse(self.manager.dispatch({"action": "release_control"})["paused"])

    def test_clean_url_keeps_resource_parameters_but_removes_tracking_and_secrets(self):
        self.assertEqual(
            b.clean_url("https://example.test/watch?v=a&v=b&%63ode=fake&id_token=x&"
                        "UTM_medium=y&fbclid=z&gclid=z&session=secret#auth"),
            "https://example.test/watch?v=a&v=b",
        )
        self.assertEqual(b.clean_url("https://user:password@example.test/"), "")
        self.assertEqual(b.clean_url("about:blank"), "")

    def test_public_browser_cannot_check_or_export_owner_credentials(self):
        target = {"role": "researcher", "shared": True}
        for action in ("sign_in", "export_cookies", "reset_profile"):
            self.assertFalse(self.manager.dispatch({"action": action, **target})["ok"])
        self.assertFalse(self.manager.dispatch({"action": "signed_in", **target})["signedIn"])
        self.assertFalse(self.manager.dispatch({
            "action": "open", "url": "https://example.test/oauth/callback?code=synthetic", **target,
        })["ok"])

    def test_public_browser_rechecks_server_redirects_before_following(self):
        worker = b._ProfileWorker(self.root, ("@anonymous/p", "researcher"))
        self.addCleanup(worker.executor.shutdown)
        context = Mock()
        worker._install_route_guard(context)
        guard = context.route.call_args.args[1]

        for target in ("/article", "/oauth/callback?code=synthetic"):
            with self.subTest(target=target), patch.object(
                    b, "is_safe_public_url", side_effect=lambda url, **_: (True, url)):
                route = Mock()
                route.request.url = "https://example.test/start"
                route.request.method = "GET"
                route.request.is_navigation_request.return_value = True
                route.fetch.return_value.status = 302
                route.fetch.return_value.headers = {"location": target}
                guard(route)
                route.fetch.assert_called_once_with(max_redirects=0, timeout=20000)
                route.continue_.assert_not_called()
                if target == "/article":
                    route.abort.assert_not_called()
                    self.assertIn("https://example.test/article", route.fulfill.call_args.kwargs["body"])
                else:
                    route.fulfill.assert_not_called()
                    route.abort.assert_called_once_with("blockedbyclient")

    def test_independent_workers_and_ordered_profile(self):
        barrier = threading.Barrier(2, timeout=5)
        calls = []
        def work(worker, req):
            calls.append((worker.identity, threading.get_ident()))
            barrier.wait()
            return {"ok": True}

        with patch.object(b._ProfileWorker, "_handle", work), concurrent.futures.ThreadPoolExecutor(2) as pool:
            jobs = [pool.submit(self.manager.dispatch, {"role": r, "action": "open"})
                    for r in ("producer", "editor")]
            self.assertTrue(all(job.result()["ok"] for job in jobs))
            self.assertNotEqual(calls[0][1], calls[1][1])

    def test_cancel_queued_action_without_replay(self):
        started, release = threading.Event(), threading.Event()
        calls = []
        def work(worker, req):
            calls.append(req["action"])
            started.set()
            release.wait(5)
            return {"ok": True}

        with patch.object(b._ProfileWorker, "_handle", work), concurrent.futures.ThreadPoolExecutor(1) as pool:
            first = pool.submit(self.manager.dispatch, {"action": "open"})
            self.assertTrue(started.wait(2))
            queued = self.manager.dispatch({"action": "click"}, timeout=0.05)
            release.set()
            self.assertFalse(queued["ok"])
            self.assertTrue(first.result()["ok"])
            self.manager.shutdown()
            self.assertEqual(calls, ["open"])

    def test_public_actions_are_held(self):
        for label in ("Post", "Post all", " publish\n", "Reply", "Send", "Buy now", "Pay $12", "Delete post", "Follow"):
            self.assertTrue(b.is_public_action(label), label)
        for label in ("Search", "Next", "Read post about bridges", "Comments (12)", "Posts", "Log in", ""):
            self.assertFalse(b.is_public_action(label), label)

    def test_safe_checkpoints_and_profile_controls(self):
        self.assertFalse(self.manager.dispatch({"action": "reset_profile", "projectId": "../bad"})["ok"])
        for action in ("reset_profile", "set_paused", "sleep_all", "pop_out", "dock"):
            self.assertFalse(self.manager.dispatch({"action": action, "fromAgent": True})["ok"])
        for url in ("https://host/?code=test", "https://host/?access_token=test",
                    "https://user:pass@host/", "https://host/oauth/callback"):
            self.assertFalse(b.resumable_url(url))
        self.assertEqual(b.resumable_url("https://host/watch?v=123#token"), "https://host/watch?v=123")
        checkpoint = self.root / "ca_tabs.json"
        checkpoint.write_text("invalid")
        self.assertEqual(b.saved_tabs(self.root), ([], 0))
        urls = [f"https://site.test/{i}" for i in range(8)]
        checkpoint.write_text(json.dumps({"tabs": urls, "activeIndex": 6}))
        self.assertEqual(b.saved_tabs(self.root), (urls[3:7], 3))


@unittest.skipUnless(b.find_chromium_exe(), "Set PLAYWRIGHT_BROWSERS_PATH to the Windows runtime")
class BrowserSessions(unittest.TestCase):
    # All requests are fulfilled by this handler, including subresources.
    origin = "https://93.184.216.34"

    @staticmethod
    def intercept(worker, context):
        def serve(route):
            route.fulfill(status=200, content_type="text/html", body="""
                <title>Fixture</title><body><a href="/next" target="_blank">Inspect next</a>
                <p id="state"></p><script>
                if (location.pathname === '/tall') document.body.style.height = "4000px";
                if (location.pathname === '/compose') document.body.insertAdjacentHTML('beforeend',
                  `<form onsubmit="event.preventDefault();this.append('SENT')"><input aria-label="Message"><button>Publish now</button></form>`);
                if (location.pathname === '/logout') {
                  document.cookie='fixture=; Max-Age=0; Path=/; Secure';
                  localStorage.removeItem('fixture');
                }
                if (location.pathname === '/start') {
                  document.cookie = 'fixture=yes; Max-Age=3600; Path=/; Secure';
                  localStorage.setItem('fixture','yes');
                }
                document.getElementById('state').textContent =
                  document.cookie.includes('fixture=yes') && localStorage.fixture === 'yes'
                  ? 'Signed in' : 'Guest';
                </script></body>""")
        context.route("**/*", serve)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        # Windows may release a Chromium database handle after the process exits.
        def cleanup():
            for attempt in range(8):
                try:
                    tmp.cleanup()
                    return
                except PermissionError:
                    if attempt == 7:
                        raise
                    time.sleep(0.05 * 2 ** attempt)
        self.addCleanup(cleanup)
        self.root = Path(tmp.name)
        enter(self, patch.object(b._ProfileWorker, "_install_route_guard", self.intercept))
        self.restart()

    def restart(self):
        if hasattr(self, "manager"):
            self.manager.shutdown()
        self.manager = b.BrowserManager(self.root, max_active=2)
        self.manager.start()
        manager = self.manager
        self.addCleanup(lambda: self.assertTrue(manager.shutdown()["ok"]))

    def run_action(self, action, role="editor", project="p", **kwargs):
        response = self.manager.dispatch(dict(action=action, projectId=project, role=role, **kwargs))
        self.assertTrue(response.get("ok"), response.get("error"))
        return response

    def test_sign_in_window_is_an_ordinary_browser_and_requires_release(self):
        class Window:
            code = None
            def poll(self):
                return self.code
        window, started = Window(), []
        def open_window(args):
            started.append(args)
            return window
        target = dict(project="p", role="social-manager", shared=True)
        with sign_in_dns(), patch.object(b.subprocess, "Popen", open_window):
            asked = self.manager.dispatch(dict(action="sign_in", projectId="p", role="social-manager",
                                               shared=True, site="x", fromAgent=True))
            self.assertFalse(asked["ok"])
            self.assertEqual(started, [])
            opened = self.run_action("sign_in", site="x", **target)
        self.assertTrue(opened["signInOpen"])
        args = started[0]
        self.assertEqual(args[-1], "https://x.com/i/flow/login")
        self.assertIn(f"--user-data-dir={self.root / 'shared-browser' / 'site-data'}", args)
        self.assertFalse([a for a in args if "remote-debugging" in a or "automation" in a])
        self.assertTrue(self.run_action("status", "producer", "other", shared=True)["pausedByUser"])
        self.assertTrue(self.run_action("status", **target)["signInOpen"])
        window.code = 0
        after = self.run_action("status", **target)
        self.assertFalse(after.get("signInOpen", False))
        self.assertTrue(after["pausedByUser"])
        self.assertTrue(after["auth_redacted"])
        self.assertFalse(self.run_action("release_control", **target)["pausedByUser"])
        self.assertTrue(self.run_action("open", url=self.origin + "/start", **target)["ok"])
        # A pause the creator set earlier outlasts the sign-in window.
        self.run_action("set_paused", paused=True, **target)
        window.code = None
        with sign_in_dns(), patch.object(b.subprocess, "Popen", open_window):
            self.run_action("sign_in", site="x", **target)
        window.code = 0
        self.assertTrue(self.run_action("status", **target)["pausedByUser"])
        self.run_action("set_paused", paused=False, **target)

    def test_signed_in_reads_only_whether_the_site_cookie_exists(self):
        target = dict(project="p", role="social-manager")
        self.assertFalse(self.run_action("signed_in", site="linkedin", **target)["signedIn"])
        self.run_action("open", url=self.origin + "/start", **target)
        worker = self.manager._workers[("p", "social-manager")]
        context = next(iter(worker._sessions.values())).context
        worker.executor.submit(context.add_cookies, [dict(
            name="li_at", value="secret-value", domain=".linkedin.com", path="/",
            secure=True, expires=time.time() + 3600)]).result()
        answer = self.run_action("signed_in", site="linkedin", fromAgent=True, **target)
        self.assertFalse(answer["signedIn"])
        self.assertTrue(self.run_action("signed_in", site="linkedin", **target)["signedIn"])
        self.assertNotIn("secret-value", json.dumps(answer))
        self.assertFalse(self.run_action("signed_in", site="x", **target)["signedIn"])
        # The sign-in is still there after the browser has been closed and reopened.
        self.restart()
        self.assertTrue(self.run_action("signed_in", site="linkedin", **target)["signedIn"])
        self.assertFalse(self.run_action("signed_in", site="linkedin", project="p", role="researcher")["signedIn"])

    def test_pages_see_the_real_browser_version(self):
        page = self.run_action("open", url=self.origin + "/start")
        worker = self.manager._workers[("p", "editor")]
        session = next(iter(worker._sessions.values()))
        seen = worker.executor.submit(lambda: session.active_page().evaluate("navigator.userAgent")).result()
        real = worker.executor.submit(lambda: session.active_page().evaluate(
            "navigator.userAgentData.getHighEntropyValues(['uaFullVersion']).then(v => v.uaFullVersion)")).result()
        self.assertNotIn("Headless", seen)
        self.assertIn(f"Chrome/{real.split('.')[0]}.0.0.0 Safari", seen)

    def test_shared_popout_resume_and_preview(self):
        launch = b._ProfileWorker._launch
        # Exercise the visible-to-background transition in headless CI.
        with patch.object(b._ProfileWorker, "_launch",
                          lambda w, storage, exe, visible: launch(w, storage, exe, False)):
            page = self.run_action("pop_out", shared=True, url=self.origin + "/start")
            self.assertTrue(page["pausedByUser"])
            self.assertTrue(self.run_action("status", "producer", "other", shared=True)["pausedByUser"])
            self.run_action("set_paused", shared=True, paused=False)
        result = self.run_action("open", "producer", "other", shared=True,
                                 newTab=True, url=self.origin + "/read")
        self.assertIn("Signed in", result["text"])
        self.assertEqual(len(result["tabs"]), 1)
        preview = self.run_action("screenshot", "producer", "other", shared=True, onlyIfAwake=True)
        self.assertTrue(base64.b64decode(preview["imageBase64"]).startswith(b"\xff\xd8"))
        self.run_action("click", "producer", "other", shared=True,
                        xNorm=21/b.VIEWPORT_W, yNorm=16/b.VIEWPORT_H,
                        expectedUrl=self.origin + "/read")
        tabs = self.run_action("status", "producer", "other", shared=True)["tabs"]
        self.assertEqual(len(tabs), 2)
        self.assertEqual(tabs[-1]["url"], self.origin + "/next")
        self.assertEqual(len(self.run_action("status", shared=True)["tabs"]), 1)

    def test_pane_latency_and_clicks(self):
        opts = dict(shared=True, pane=True, paneWidth=680, paneHeight=740)
        page = self.run_action("open", url=self.origin + "/tall", **opts)
        self.assertEqual((page["frameWidth"], page["frameHeight"]), (680, 740))
        self.assertTrue(base64.b64decode(page["imageBase64"]).startswith(b"\xff\xd8"))
        still = self.run_action("screenshot", onlyIfAwake=True, lastFrame=page["frameId"], **opts)
        self.assertNotIn("imageBase64", still)
        def latency(params):
            start = time.monotonic()
            for _ in range(4):
                result = self.run_action("scroll", amount=110, **params)
                self.assertIn("imageBase64", result)
            return (time.monotonic() - start) / 4
        normal = latency({"shared": True})
        with patch.object(b._ProfileWorker, "_snapshot_data", side_effect=AssertionError("unexpected scan")):
            quick = latency(opts)
        print(f"Mean Chromium wheel response: default {normal*1000:.0f} ms, sidebar {quick*1000:.0f} ms")
        self.assertEqual(self.run_action("snapshot", shared=True, screenshot=False)["scrollY"], 880)
        self.run_action("scroll", direction="top", **opts)
        self.run_action("click", xNorm=20/680, yNorm=16/740, frameWidth=680, frameHeight=740, **opts)
        status = self.run_action("status", shared=True)
        self.assertEqual(status["tabs"][-1]["url"], self.origin+"/next")

    def test_storage_restart_isolation_pause_and_reset(self):
        self.assertIn("Signed in", self.run_action("open", url=self.origin+"/start")["text"])
        self.run_action("open", url=self.origin+"/read")
        self.run_action("new_tab", url=self.origin+"/extra")
        self.run_action("new_tab", url=self.origin+"/last")
        self.run_action("switch_tab", tabIndex=1)
        self.run_action("set_paused", paused=True)
        self.restart()
        status = self.run_action("screenshot", onlyIfAwake=True)
        self.assertFalse(status["awake"])
        self.assertTrue(status["pausedByUser"])
        self.assertEqual(status["url"], self.origin+"/extra")
        agent = self.run_action("status", fromAgent=True)
        self.assertTrue(agent["anonymous"])
        self.assertTrue(agent["pausedByUser"])
        self.assertIn("Guest", self.run_action("open", "producer", url=self.origin+"/read")["text"])
        self.assertIn("Guest", self.run_action("open", project="other", url=self.origin+"/read")["text"])
        self.run_action("set_paused", paused=False)
        self.assertIn("Guest", self.run_action("open", url=self.origin+"/read", fromAgent=True)["text"])
        data = self.run_action("snapshot", screenshot=False)
        self.assertEqual(data["url"], self.origin+"/extra")
        self.assertIn("Signed in", data["text"])
        self.assertFalse(self.run_action("reset_profile")["hasSavedProfile"])
        self.assertIn("Guest", self.run_action("open", url=self.origin+"/read")["text"])
        self.assertTrue(self.run_action("status", project="other")["hasSavedProfile"])

    def test_agent_cannot_press_public_controls(self):
        def act(action, role="producer", **kw):
            return self.manager.dispatch(dict(action=action, role=role, projectId="p", shared=True, fromAgent=True, **kw))
        def ref(page, name):
            return next(e["ref"] for e in page["elements"] if name in (e.get("name") or e.get("text") or ""))
        page = act("open", url=self.origin+"/compose")
        for held in (act("click", ref=ref(page, "Publish now")), act("click", text="Publish now"),
                     act("type", ref=ref(page, "Message"), text="Hi", submit=True)):
            self.assertTrue(held.get("needsUser"), held)
        # A held submission no longer enters the text first, so the field is focused on purpose.
        self.assertFalse(act("snapshot")["elements"][1].get("value"))
        self.assertTrue(act("click", ref=ref(page, "Message"))["ok"])
        self.assertTrue(act("press", key="Enter").get("needsUser"))
        self.assertNotIn("SENT", act("snapshot")["text"])
        self.assertTrue(act("type", ref=ref(page, "Message"), text="Hi")["ok"])
        social = act("open", "social-manager", url=self.origin+"/compose")
        self.assertTrue(social["ok"])
        self.assertTrue(act("type", "social-manager", ref=ref(social, "Message"), text="Hi", submit=True)["needsUser"])
        self.assertTrue(act("scroll", "social-manager")["ok"])

    def test_shared_login_across_ten_projects_with_separate_tabs(self):
        def open_at(path, project, role="editor"):
            return self.run_action("open", role, project, shared=True, url=self.origin+path)
        open_at("/start", "home", "creator-manager")
        self.assertIn("Signed in", open_at("/main", "home", "creator-manager")["text"])
        for i in range(10):
            res = open_at(f"/read-{i}", f"p{i}", "producer")
            self.assertIn("Signed in", res["text"])
            self.assertEqual([tab["url"] for tab in res["tabs"]], [self.origin+f"/read-{i}"])
        self.assertIn("Guest", self.run_action("open","producer","p9",url=self.origin+"/read",fromAgent=True)["text"])
        self.run_action("set_paused", "producer", "p9", shared=True, paused=True)
        blocked = self.manager.dispatch(dict(action="snapshot",projectId="p9",role="producer",shared=True,fromAgent=True))
        self.assertTrue(blocked["pausedByUser"])
        self.restart()
        self.assertTrue(self.run_action("status","producer","p9",shared=True)["pausedByUser"])
        self.run_action("set_paused",shared=True,paused=False)
        for project in ("p9","p0"):
            restored = self.run_action("snapshot","producer",project,shared=True,screenshot=False)
            self.assertIn("Signed in",restored["text"])
            self.assertEqual(restored["url"],self.origin+"/read-"+project[1:])
        open_at("/logout","p0")
        self.assertIn("Guest",open_at("/read","p9","producer")["text"])
        self.assertFalse(self.manager.dispatch(dict(action="reset_profile",shared=True))["ok"])
        self.run_action("reset_profile",shared=True,confirmSharedReset=True)
        self.assertFalse(self.run_action("status","producer","p9",shared=True)["hasSavedProfile"])
        self.run_action("open", "producer", "p9", url=self.origin+"/read")
        self.assertTrue(self.run_action("status","producer","p9")["hasSavedProfile"])

    def test_warm_parallel_and_sleep(self):
        roles = ["editor", "producer"]
        for role in roles:
            self.run_action("open", role, url=self.origin+"/read", fromAgent=True)
        def job(role):
            return self.run_action("wait", role, waitMs=1200, fromAgent=True)
        start = time.monotonic()
        for role in roles:
            job(role)
        serial = time.monotonic() - start
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            start = time.monotonic()
            results = list(pool.map(job, roles))
            parallel = time.monotonic() - start
        print(f"Two 1.2s waits with snapshots: serial {serial:.2f}s, concurrent {parallel:.2f}s")
        self.assertTrue(all(r["awakeCount"] == 2 for r in results))
        self.assertTrue(all("path" not in r and "imageBase64" not in r for r in results))
        self.assertTrue(self.run_action("snapshot", fromAgent=True).get("path"))
        self.assertEqual(self.run_action("sleep_all")["awakeCount"], 0)
        self.assertFalse(self.run_action("screenshot", onlyIfAwake=True, fromAgent=True)["awake"])

    @unittest.skipUnless(os.name == "nt", "Windows tray lifecycle")
    def test_tray_shutdown_drains_chromium(self):
        import ctypes
        from ctypes import wintypes
        name = "Local\\CreatorAgent_Browser_" + uuid.uuid4().hex
        token = uuid.uuid4().hex
        env = dict(os.environ, CREATOR_BROWSER_TOKEN=token, CREATOR_BROWSER_DATA_DIR=str(self.root),
                   CREATOR_BROWSER_EXIT_EVENT=name)
        proc = subprocess.Popen([sys.executable, "-X", "utf8", b.__file__],
                                stdout=subprocess.PIPE, env=env, text=True)
        handles = []
        kernel = ctypes.WinDLL("kernel32")
        kernel.OpenEventW.restype = wintypes.HANDLE
        kernel.OpenEventW.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.LPCWSTR)
        kernel.SetEvent.argtypes = kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        try:
            port = json.loads(proc.stdout.readline())["port"]
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
            try:
                conn.request("POST", "/v1/browser", json.dumps({"action": "new_tab"}),
                             {"Authorization": "Bearer " + token})
                result = json.loads(conn.getresponse().read())
                self.assertTrue(result.get("awake"), result.get("error"))
            finally:
                conn.close()
            for suffix in ("", "_Done"):
                handle = kernel.OpenEventW(0x100002, False, name + suffix)
                self.assertTrue(handle)
                handles.append(handle)
            self.assertTrue(kernel.SetEvent(handles[0]))
            self.assertEqual(kernel.WaitForSingleObject(handles[1], 10000), 0)
            self.assertEqual(proc.wait(6), 0)
            self.assertTrue((self.root / "browser-profiles/home/creator-manager/ca_tabs.json").is_file())
        finally:
            for handle in handles:
                kernel.CloseHandle(handle)
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            proc.stdout.close()


class _Site:
    """A synthetic signed-in site on loopback. It counts everything that reaches it."""

    HOME = """<title>Tableau de bord</title><p id="who">{who}</p><p id="log"></p>
<a href="/article">Lire l'article</a>
<a href="/article?tab=1" target="_blank">Ouvrir à part</a>
<form action="/search" method="get"><input name="q" aria-label="Rechercher"><button>検索</button></form>
<form action="/post" method="post"><input name="body" aria-label="Mensaje"><button>Publicar</button></form>
<button id="icon" onclick="send('/like')"><svg width="16" height="16"><circle cx="8" cy="8" r="6"/></svg></button>
<button onclick="send('/confirm-it')">OK</button>
<div role="button" tabindex="0" onclick="send('/yes')">はい</div>
<a href="#" onclick="send('/remove');return false">删除</a>
<a href="/logout">Abmelden</a>
<a href="/go?next=/logout">Weiter</a>
<a href="/go?next=/article">Suite</a>
<a href="http://localhost:{port}/go?next=http://127.0.0.1:{port}/logout">Partner</a>
<button aria-expanded="false" onclick="log.textContent='Détails ouverts'">Détails</button>
<button aria-expanded="false" onclick="send('/sneaky')">Mehr</button>
<button aria-haspopup="true" onclick="window.open('/pay')">Optionen</button>
<button aria-expanded="false" onclick="file.click()">Importer</button>
<input type="file" id="file" aria-label="Fichier"><label for="file">Joindre</label>
<select aria-label="Trier" onchange="location='/delete/7'"><option>Récent</option><option>Ancien</option></select>
<form action="/prefs" method="post"><select aria-label="Langue" name="l" onchange="this.form.submit()">
<option>fr</option><option>de</option></select></form>
<input type="checkbox" aria-label="Notifications" onchange="send('/notify')">
<textarea aria-label="Note" onkeydown="if(event.key==='Enter')send('/note')"></textarea>
<button onclick="fetch('/api/more').then(()=>log.textContent='Plus chargé')">Charger plus</button>
<script>const log=document.getElementById('log'),file=document.getElementById('file');
function send(p){fetch(p,{method:'POST',body:'x'}).catch(()=>{})}
if(location.search.includes('poll'))setInterval(()=>fetch('/poll'),100)</script>"""
    PAGES = {
        "/signin": """<title>Sign in</title><form method="post" action="/session">
<input name="user" aria-label="User" autocomplete="username"><input type="password" name="pw" aria-label="Password">
<button>Sign in</button></form>""",
        "/lazy": "<title>Lazy</title><p>reading</p><script>setTimeout(()=>{location.href='/delete/9'},400)</script>",
        "/meta": '<title>Meta</title><meta http-equiv="refresh" content="0.4;url=/logout"><p>reading</p>',
        "/autopost": """<title>Auto</title><form id="f" method="post" action="/post"><input name="a" value="1"></form>
<script>setTimeout(()=>document.getElementById('f').submit(),400)</script>""",
        "/morph": """<title>Morph</title><a id="l" href="/article" style="position:fixed;top:0">Annuler</a>
<script>addEventListener('scroll',()=>{l.textContent='Autre';l.href='/article?other=1'})</script>
<div style="height:3000px"></div>""",
        "/moves": """<title>Moves</title><a href="/article">Lire</a>
<script>addEventListener('scroll',()=>{location.href='/article?moved=1'})</script><div style="height:3000px"></div>""",
    }

    def __init__(self):
        site = self
        self.effects, self.reads, self.signins, self.switch_to = [], [], [], ""
        self.polled_as = ""

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def who(self):
                found = re.search(r"session=(\w+)", self.headers.get("Cookie", ""))
                return found.group(1) if found else ""

            def send(self, body, status=200, headers=()):
                data = body.encode()
                self.send_response(status)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                for name, value in headers:
                    self.send_header(name, value)
                self.end_headers()
                self.wfile.write(data)

            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
                if self.path == "/session":
                    # Only the creator's own sign-in form reaches this.
                    name = urllib.parse.parse_qs(body).get("user", ["alice"])[0]
                    site.signins.append(name)
                    return self.send("", 303, [("Location", "/home"), ("Set-Cookie", f"session={name}; HttpOnly; Path=/; Max-Age=3600")])
                site.effects.append((self.command, self.path, body))
                self.send("<title>Changed</title><p>changed</p>")

            do_PUT = do_DELETE = do_PATCH = do_POST

            def do_GET(self):
                url = urllib.parse.urlsplit(self.path)
                if url.path in ("/logout", "/pay") or url.path.startswith("/delete/"):
                    site.effects.append(("GET", self.path, ""))
                    return self.send("<title>Changed</title><p>changed</p>")
                if url.path == "/go":
                    return self.send("", 302, [("Location", urllib.parse.parse_qs(url.query)["next"][0])])
                if url.path == "/poll":
                    site.polled_as = self.who()
                    switch = [("Set-Cookie", f"session={site.switch_to}; HttpOnly; Path=/; Max-Age=3600")] if site.switch_to else []
                    return self.send("ok", 200, switch)
                site.reads.append(self.path)
                who = self.who()
                page = site.HOME if url.path == "/home" else site.PAGES.get(
                    url.path, "<title>Article</title><p>Un article public.</p><p id='who'>{who}</p><a href='/home'>Retour</a>")
                visitor = [] if who or url.path != "/home" else [("Set-Cookie", "visitor=v1; HttpOnly; Path=/")]
                self.send(page.replace("{who}", who or "Guest").replace("{port}", str(site.port)), 200, visitor)

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.origin = f"http://127.0.0.1:{self.port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


@unittest.skipUnless(b.find_chromium_exe(), "Set PLAYWRIGHT_BROWSERS_PATH to the Windows runtime")
class OwnerControl(unittest.TestCase):
    """The real service, route guard and effect gate against a counting loopback site.

    Only the address check is told that this one loopback port is public.
    """

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.site = _Site()
        self.addCleanup(self.site.close)
        real, mine = b.is_safe_public_url, {f"127.0.0.1:{self.site.port}", f"localhost:{self.site.port}"}

        def safe(raw_url, *, allow_blank=False):
            if urllib.parse.urlsplit(raw_url or "").netloc in mine:
                return True, raw_url
            return real(raw_url, allow_blank=allow_blank)
        enter(self, patch.object(b, "is_safe_public_url", safe))
        self.manager = b.BrowserManager(self.root, max_active=2)
        self.manager.start()
        self.addCleanup(self.manager.shutdown)
        self.where = dict(projectId="p", role="producer")

    def owner(self, action, **kw):
        res = self.manager.dispatch({"action": action, **self.where, **kw})
        self.assertTrue(res.get("ok"), res.get("error"))
        return res

    def agent(self, action, **kw):
        return self.manager.dispatch({"action": action, **self.where, "fromAgent": True, "screenshot": False, **kw})

    def ok(self, action, **kw):
        res = self.agent(action, **kw)
        self.assertTrue(res.get("ok"), res.get("error"))
        return res

    def held(self, res, *, stopped_in_flight=False):
        self.assertFalse(res.get("ok"), res)
        self.assertTrue(res.get("needsUser"), res)
        self.assertEqual("stopped before it left" in res["error"], stopped_in_flight, res["error"])
        return res

    @staticmethod
    def ref(page, name="", **attrs):
        for e in page["elements"]:
            if (e.get("name") or "") == name and all(e.get(k) == v for k, v in attrs.items()):
                return e["ref"]
        raise AssertionError(f"No control named {name!r} {attrs} in {page['elementsText']}")

    def owner_fixture_input(self, *, submit=False, **fields):
        identity = ("@shared", "@shared") if self.where.get("shared") else (self.where["projectId"], self.where["role"])
        worker = self.manager._workers[identity]
        session = worker._sessions[b._profile_key(self.where["projectId"], self.where["role"])]

        def enter():
            page = session.active_page()
            for label, value in fields.items():
                page.get_by_label(label).fill(value)
            if submit:
                page.get_by_role("button", name="Sign in").click()

        worker.executor.submit(enter).result()

    def sign_in(self, user="alice", secret="correct-horse-battery", *, seed_agent=True):
        self.owner("open", url=self.site.origin + "/signin")
        self.owner_fixture_input(submit=True, User=user, Password=secret)
        self.assertIn(user, self.owner("wait", waitMs=300)["text"])
        self.assertEqual(self.site.signins[-1], user)
        self.assertEqual(self.site.effects, [])
        if seed_agent:
            # Synthetic cookie only: exercise authenticated-site restrictions
            # inside a temporary browser without borrowing the owner's storage.
            self.assertIn("Guest", self.ok("open", url=self.site.origin + "/article")["text"])
            worker = self.manager._workers[("@anonymous/" + self.where["projectId"], self.where["role"])]
            session = next(iter(worker._sessions.values()))
            cookies = [{"name": "session", "value": user, "url": self.site.origin, "httpOnly": True}]
            worker.executor.submit(session.context.add_cookies, cookies).result()
            (session.profile_dir / "ca_public").unlink(missing_ok=True)

    def home(self, query=""):
        page = self.ok("open", url=self.site.origin + "/home" + query)
        self.assertIn("alice", page["text"])
        return page

    def test_controls_on_a_signed_in_site_are_not_pressed_in_any_language_or_shape(self):
        self.sign_in()
        # Judged from the control itself, before anything is pressed.
        for name in ("Publicar", "", "OK", "はい", "删除", "Abmelden", "Notifications", "Charger plus", "Fichier"):
            page = self.home()
            role = {"": "button", "Notifications": "checkbox"}.get(name)
            target = self.ref(page, name, **({"role": role} if role else {}))
            self.held(self.agent("click", ref=target))
        for text in ("Publicar", "OK", "はい", "删除", "Joindre"):
            self.held(self.agent("click", text=text))
        # These look like harmless open/close controls or plain links. What they then try is stopped.
        for name in ("Mehr", "Optionen", "Importer", "Weiter", "Partner"):
            page = self.home()
            stopped = self.held(self.agent("click", ref=self.ref(page, name)), stopped_in_flight=True)
            self.assertTrue(stopped.get("staleSnapshot"))
        self.assertEqual(self.site.effects, [])
        self.assertIn("alice", self.home()["text"])

    def test_reading_a_signed_in_site_still_works(self):
        self.sign_in()
        page = self.home()
        article = self.ok("click", ref=self.ref(page, "Lire l'article"))
        self.assertTrue(article["url"].endswith("/article"))
        self.assertIn("alice", article["text"])
        page = self.home()
        found = self.ok("type", ref=self.ref(page, "Rechercher"), text="ponts", submit=True)
        self.assertTrue(found["url"].endswith("/search?q=ponts"), found["url"])
        page = self.home()
        self.ok("click", ref=self.ref(page, "Rechercher"))
        self.assertTrue(self.ok("press", key="Enter")["url"].endswith("/search?q="))
        page = self.home()
        found = self.ok("click", ref=self.ref(page, "検索"))
        self.assertIn("/search", found["url"])
        page = self.home()
        self.assertIn("Détails ouverts", self.ok("click", ref=self.ref(page, "Détails"))["text"])
        page = self.home()
        # A redirect is followed once the address it leads to has been judged.
        self.assertTrue(self.ok("click", ref=self.ref(page, "Suite"))["url"].endswith("/article"))
        page = self.home()
        popup = self.ok("click", ref=self.ref(page, "Ouvrir à part"))
        self.assertEqual(len(popup["tabs"]), 2)
        self.assertTrue(popup["url"].endswith("/article?tab=1"))
        page = self.home()
        self.assertTrue(self.ok("hover", ref=self.ref(page, "Lire l'article"))["ok"])
        self.assertTrue(self.ok("scroll", direction="down")["ok"])
        self.assertEqual(self.site.effects, [])
        self.assertIn("/search?q=ponts", self.site.reads)

    def test_keyboard_enter_and_form_entry_cannot_submit(self):
        self.sign_in()
        page = self.home()
        self.held(self.agent("type", ref=self.ref(page, "Mensaje"), text="Hola a todos", submit=True))
        # Nothing was entered before the decision.
        fields = {e["name"]: e for e in self.ok("snapshot")["elements"]}
        self.assertNotIn("value", fields["Mensaje"])
        self.ok("type", ref=self.ref(page, "Mensaje"), text="Hola")
        self.held(self.agent("press", key="Enter"))
        self.ok("press", key="Tab")
        self.held(self.agent("press", key="Enter"))
        self.held(self.agent("press", key="Space"))
        page = self.home()
        self.ok("click", ref=self.ref(page, "Note"))
        self.held(self.agent("press", key="Enter"))
        # A choice may save itself as it is made, so on a signed-in site it is not made at all.
        for name, value in (("Langue", "de"), ("Trier", "Ancien")):
            page = self.home()
            self.held(self.agent("select", ref=self.ref(page, name), value=value))
            chosen = {e["name"]: e.get("value") for e in self.ok("snapshot")["elements"]}
            self.assertNotEqual(chosen[name], value)
        page = self.ok("open", url=self.site.origin + "/signin")
        self.assertTrue(page["auth_redacted"])
        self.held(self.agent("type", ref="e2", text="guess"))
        self.held(self.agent("click", text="Sign in"))
        self.assertEqual(self.site.effects, [])
        self.assertEqual(self.site.signins, ["alice"])

    def test_redirects_popups_and_pages_that_move_on_their_own_cannot_act(self):
        self.sign_in()
        base = self.site.origin
        for url in (base + "/logout", base + "/delete/1", base + "/go?next=/logout",
                    f"http://localhost:{self.site.port}/go?next={base}/pay"):
            for action in ("open", "snapshot", "new_tab"):
                res = self.agent(action, url=url)
                self.assertFalse(res.get("ok"), (action, url, res))
                self.assertTrue(res.get("needsUser"), (action, url, res))
        for path in ("/lazy", "/meta", "/autopost"):
            # The page tries a moment after it loads; the stop is reported on whichever action sees it.
            target = {**self.where, "projectId": path[1:], "fromAgent": True, "screenshot": False}
            answers = [self.manager.dispatch({**target, "action": "open", "url": base + path})]
            time.sleep(0.8)
            answers.append(self.manager.dispatch({**target, "action": "wait", "waitMs": 300}))
            self.assertTrue([a for a in answers if not a.get("ok") and a.get("needsUser")], (path, answers))
        self.assertEqual(self.site.effects, [])
        self.assertIn("alice", self.owner("open", url=base + "/home")["text"])

    def test_a_ref_stops_working_when_the_page_tab_or_control_changed(self):
        self.sign_in()
        base = self.site.origin
        # The creator moved the page.
        page = self.home()
        link = self.ref(page, "Lire l'article")
        self.owner("open", url=base + "/article", anonymous=True)
        self.assertTrue(self.agent("click", ref=link).get("staleSnapshot"))
        # The page moved on its own.
        page = self.ok("open", url=base + "/moves")
        self.owner("scroll", direction="down", anonymous=True)
        time.sleep(0.5)
        self.assertTrue(self.agent("click", ref=self.ref(page, "Lire")).get("staleSnapshot"))
        # The same control now means something else.
        page = self.ok("open", url=base + "/morph")
        self.owner("scroll", direction="down", anonymous=True)
        time.sleep(0.3)
        self.assertTrue(self.agent("click", ref=self.ref(page, "Annuler")).get("staleSnapshot"))
        fresh = self.ok("snapshot")
        self.assertTrue(self.ok("click", ref=self.ref(fresh, "Autre"))["url"].endswith("/article?other=1"))
        # The creator changed tab.
        page = self.home()
        self.owner("new_tab", url=base + "/article", anonymous=True)
        self.owner("switch_tab", tabIndex=0, anonymous=True)
        self.assertTrue(self.agent("click", ref=self.ref(page, "Lire l'article")).get("staleSnapshot"))
        # The creator's own preview click is tied to the frame it was made on.
        stale = self.manager.dispatch({"action": "click", **self.where, "xNorm": 0.5, "yNorm": 0.5,
                                       "expectedUrl": base + "/somewhere-else"})
        self.assertFalse(stale["ok"])
        stale = self.manager.dispatch({"action": "click", **self.where, "pane": True, "xNorm": 0.5, "yNorm": 0.5,
                                       "frameWidth": 10, "frameHeight": 10})
        self.assertFalse(stale["ok"])
        self.assertEqual(self.site.effects, [])

    def test_switching_account_invalidates_what_the_agent_saw(self):
        # Even an account change in a temporary fixture invalidates observed controls.
        self.where = dict(projectId="p", role="producer", shared=True)
        other = dict(projectId="q", role="project-manager", shared=True, fromAgent=True, screenshot=False)
        self.sign_in()
        page = self.home("?poll=1")
        link = self.ref(page, "Lire l'article")
        self.assertIn("Guest", self.manager.dispatch({"action": "open", **other, "url": self.site.origin + "/article"})["text"])
        self.site.switch_to = "bob"
        worker = self.manager._workers[("@anonymous/p", "producer")]
        session = worker._sessions[b._profile_key("p", "producer")]
        deadline = time.time() + 15
        while self.site.polled_as != "bob" and time.time() < deadline:
            worker.executor.submit(lambda: session.active_page().wait_for_timeout(200)).result()
        self.assertEqual(self.site.polled_as, "bob")
        self.assertTrue(self.agent("click", ref=link).get("staleSnapshot"))
        self.site.switch_to = ""
        fresh = self.ok("reload")
        self.assertIn("bob", fresh["text"])
        self.assertIn("bob", self.ok("click", ref=self.ref(fresh, "Lire l'article"))["text"])
        answers = json.dumps([page, fresh])
        self.assertNotIn("session=", answers)
        self.assertEqual(self.site.effects, [])

    def test_the_creator_taking_over_stops_running_and_queued_agent_input_at_once(self):
        self.sign_in()
        page = self.home()
        search, link = self.ref(page, "Rechercher"), self.ref(page, "Lire l'article")
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            running = pool.submit(self.agent, "wait", waitMs=8000)
            time.sleep(0.5)
            queued = pool.submit(self.agent, "type", ref=search, text="en attente", submit=True)
            time.sleep(0.3)
            started = time.monotonic()
            paused = self.owner("set_paused", paused=True)
            took = time.monotonic() - started
            self.assertTrue(paused["pausedByUser"])
            self.assertLess(took, 2.0)
            for res in (running.result(), queued.result()):
                self.assertFalse(res["ok"], res)
                self.assertTrue(res["pausedByUser"], res)
        self.assertTrue(self.agent("snapshot")["pausedByUser"])
        self.assertFalse(self.agent("set_paused", paused=False)["ok"])
        self.assertTrue(self.agent("snapshot")["pausedByUser"])
        self.owner("set_paused", paused=False)
        # What the agent saw before the takeover is not good afterwards.
        self.assertTrue(self.agent("click", ref=link).get("staleSnapshot"))
        fresh = self.ok("snapshot")
        self.assertTrue(self.ok("click", ref=self.ref(fresh, "Lire l'article"))["url"].endswith("/article"))
        self.assertFalse([r for r in self.site.reads if "attente" in r])

        # Clicking the preview during active automation also takes control.
        page = self.home()
        search = self.ref(page, "Rechercher")
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            running = pool.submit(self.agent, "wait", waitMs=8000)
            time.sleep(0.5)
            queued = pool.submit(self.agent, "type", ref=search, text="en attente", submit=True)
            time.sleep(0.3)
            started = time.monotonic()
            stopped = self.owner("click", xNorm=0.9, yNorm=0.9, anonymous=True)
            self.assertTrue(stopped["pausedByUser"])
            self.assertLess(time.monotonic() - started, 2.0)
            for res in (running.result(), queued.result()):
                self.assertFalse(res["ok"], res)
                self.assertTrue(res.get("staleSnapshot"), res)
        self.assertFalse([r for r in self.site.reads if "attente" in r])
        self.assertEqual(self.site.effects, [])

    def test_stop_cancels_old_work_without_leaving_the_tab_paused(self):
        self.sign_in()
        page = self.home()
        search = self.ref(page, "Rechercher")
        worker = self.manager._workers[("@anonymous/p", "producer")]

        wait_started = threading.Event()
        original_still_agent = b._ProfileWorker._still_agent

        def signal_wait(worker, req, pause):
            if req.get("fromAgent") and req.get("action") == "wait":
                wait_started.set()
            return original_still_agent(worker, req, pause)

        enter(self, patch.object(b._ProfileWorker, "_still_agent", signal_wait))
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            with self.manager._changed:
                self.assertTrue(self.manager._changed.wait_for(lambda: worker.pending == 0, timeout=5))
            running = pool.submit(self.agent, "wait", waitMs=8000)
            self.assertTrue(wait_started.wait(5))
            queued = pool.submit(self.agent, "type", ref=search, text="en attente", submit=True)
            with self.manager._changed:
                self.assertTrue(self.manager._changed.wait_for(lambda: worker.pending >= 2, timeout=2))
            owner_result = self.owner("stop", anonymous=True)
            queued_result = queued.result(timeout=5)
            running_result = running.result(timeout=5)

        self.assertFalse(queued_result["ok"], queued_result)
        self.assertEqual(queued_result["error"], b.TAKEOVER)
        self.assertFalse(queued_result["pausedByUser"], queued_result)
        self.assertTrue(queued_result["staleSnapshot"], queued_result)
        self.assertFalse(running_result["ok"], running_result)
        self.assertFalse(owner_result["pausedByUser"], owner_result)
        self.assertGreater(owner_result["page_generation"], page["page_generation"])
        self.assertEqual(self.site.effects, [])
        self.assertFalse([result for result in self.site.reads if "en attente" in result])
        self.assertIn("alice", self.ok("snapshot")["text"])

    def test_access_the_creator_took_back_stays_taken_back(self):
        self.sign_in()
        page = self.home()
        link = self.ref(page, "Lire l'article")
        self.owner("set_paused", paused=True)
        for res in (self.agent("click", ref=link), self.agent("open", url=self.site.origin + "/article"),
                    self.agent("snapshot"), self.agent("press", key="Tab")):
            self.assertTrue(res.get("pausedByUser"), res)
        reads = len(self.site.reads)
        self.manager.shutdown()
        self.manager = b.BrowserManager(self.root, max_active=2)
        self.manager.start()
        self.addCleanup(self.manager.shutdown)
        self.assertTrue(self.agent("open", url=self.site.origin + "/article").get("pausedByUser"))
        self.assertEqual(len(self.site.reads), reads)
        for action in ("reset_profile", "pop_out", "sign_in", "dock", "sleep"):
            self.assertFalse(self.agent(action)["ok"], action)
        self.owner("set_paused", paused=False)
        self.assertIn("alice", self.owner("open", url=self.site.origin + "/home")["text"])
        # Clearing the profile ends the sign-in, and the agent is a guest again.
        self.owner("reset_profile")
        self.assertIn("Guest", self.ok("open", url=self.site.origin + "/home")["text"])
        self.assertEqual(self.site.effects, [])

    def test_what_the_creator_types_to_sign_in_is_never_shown_to_an_agent(self):
        self.owner("open", url=self.site.origin + "/signin")
        self.owner_fixture_input(User="alice@example.test", Password="correct-horse-battery")
        owner = self.owner("snapshot")
        self.assertTrue(owner["auth_redacted"])
        self.assertNotIn("imageBase64", owner)
        seen = json.dumps([owner, self.ok("snapshot"), self.agent("status"), self.agent("tabs")])
        self.assertNotIn("correct-horse-battery", seen)
        self.assertNotIn("alice@example.test", seen)

    def test_ten_project_tab_groups_share_a_sign_in_and_none_can_act(self):
        self.where = dict(projectId="home", role="creator-manager", shared=True)
        self.sign_in(seed_agent=False)
        for i in range(10):
            self.where = dict(projectId=f"p{i}", role="producer", shared=True)
            page = self.owner("open", url=self.site.origin + f"/home?p={i}")
            self.assertIn("alice", page["text"])
            self.assertEqual([tab["url"] for tab in page["tabs"]], [self.site.origin + f"/home?p={i}"])
            public = self.ok("open", url=self.site.origin + f"/home?p={i}")
            self.assertIn("Guest", public["text"])
            self.held(self.agent("click", ref=self.ref(public, "Publicar")))
            self.assertIn("Guest", self.ok("click", ref=self.ref(public, "Lire l'article"))["text"])
        self.where = dict(projectId="p9", role="social-manager", shared=True)
        social = self.ok("open", url=self.site.origin + "/home")
        self.assertIn("Guest", self.ok("click", ref=self.ref(social, "Lire l'article"))["text"])
        self.assertEqual(self.site.effects, [])

    def test_a_profile_nobody_signed_in_to_is_still_usable_for_public_research(self):
        page = self.ok("open", url=self.site.origin + "/home")
        self.assertIn("Guest", page["text"])
        # A visitor cookie alone does not make this an account.
        self.assertIn("Plus chargé", self.ok("click", ref=self.ref(page, "Charger plus"))["text"])
        page = self.ok("open", url=self.site.origin + "/home")
        self.assertIn("Détails ouverts", self.ok("click", ref=self.ref(page, "Détails"))["text"])
        self.assertTrue(self.ok("type", ref=self.ref(page, "Rechercher"), text="q", submit=True)["url"].endswith("?q=q"))
        # Sending a form, typing a password and attaching a file stop everywhere.
        page = self.ok("open", url=self.site.origin + "/home")
        self.held(self.agent("click", ref=self.ref(page, "Publicar")))
        self.held(self.agent("type", ref=self.ref(page, "Mensaje"), text="Hola", submit=True))
        self.held(self.agent("click", ref=self.ref(page, "Fichier")))
        self.held(self.agent("select", ref=self.ref(page, "Langue"), value="de"), stopped_in_flight=True)
        page = self.ok("open", url=self.site.origin + "/signin")
        self.assertTrue(page["auth_redacted"])
        self.held(self.agent("type", ref="e2", text="guess"))
        self.assertEqual(self.site.effects, [])
        self.assertEqual(self.site.signins, [])


if __name__ == "__main__":
    unittest.main()
