"""Run with python test/browser_service_test.py -v. No live accounts or network required."""
import base64
import concurrent.futures
import http.client
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import uuid
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "toolkit"))
import browser_service as b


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
        self.enterContext(patch.object(b._ProfileWorker, "_install_route_guard", self.intercept))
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

    def test_sign_in_window_is_an_ordinary_browser_and_agents_resume_when_it_closes(self):
        class Window:
            code = None
            def poll(self):
                return self.code
        window, started = Window(), []
        def open_window(args):
            started.append(args)
            return window
        target = dict(project="p", role="social-manager", shared=True)
        with patch.object(b.subprocess, "Popen", open_window):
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
        # Every agent waits while the creator types, in any project.
        held = self.manager.dispatch(dict(action="open", projectId="other", role="researcher", shared=True,
                                          url=self.origin + "/start", fromAgent=True))
        self.assertTrue(held["pausedByUser"])
        self.assertTrue(self.run_action("status", **target)["signInOpen"])
        window.code = 0
        after = self.run_action("status", **target)
        self.assertFalse(after.get("signInOpen", False))
        self.assertFalse(after["pausedByUser"])
        self.assertTrue(self.run_action("open", url=self.origin + "/start", fromAgent=True, **target)["ok"])
        # A pause the creator set earlier outlasts the sign-in window.
        self.run_action("set_paused", paused=True, **target)
        window.code = None
        with patch.object(b.subprocess, "Popen", open_window):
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
        self.assertTrue(answer["signedIn"])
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
            denied = self.manager.dispatch(dict(action="snapshot", projectId="other",
                                                role="producer", fromAgent=True, shared=True))
            self.assertTrue(denied["pausedByUser"])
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
        self.assertTrue(self.manager.dispatch(dict(action="snapshot", role="editor",
                                                   projectId="p", fromAgent=True))["pausedByUser"])
        self.assertIn("Guest", self.run_action("open", "producer", url=self.origin+"/read")["text"])
        self.assertIn("Guest", self.run_action("open", project="other", url=self.origin+"/read")["text"])
        self.run_action("set_paused", paused=False)
        data = self.run_action("snapshot", fromAgent=True, screenshot=False)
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
                     act("type", ref=ref(page, "Message"), text="Hi", submit=True), act("press", key="Enter")):
            self.assertTrue(held.get("needsUser"), held)
        self.assertNotIn("SENT", act("snapshot")["text"])
        self.assertTrue(act("type", ref=ref(page, "Message"), text="Hi")["ok"])
        social = act("open", "social-manager", url=self.origin+"/compose")
        self.assertTrue(social["ok"])
        self.assertTrue(act("type", "social-manager", ref=ref(social, "Message"), text="Hi")["needsUser"])
        self.assertTrue(act("scroll", "social-manager")["ok"])

    def test_shared_login_across_ten_projects_with_separate_tabs(self):
        def open_at(path, project, role="editor"):
            return self.run_action("open", role, project, shared=True, url=self.origin+path, fromAgent=True)
        open_at("/start", "home", "creator-manager")
        self.assertIn("Signed in", open_at("/main", "home", "creator-manager")["text"])
        for i in range(10):
            res = open_at(f"/read-{i}", f"p{i}", "producer")
            self.assertIn("Signed in", res["text"])
            self.assertEqual([tab["url"] for tab in res["tabs"]], [self.origin+f"/read-{i}"])
        self.assertIn("Guest", self.run_action("open","producer","p9",url=self.origin+"/read",fromAgent=True)["text"])
        self.run_action("set_paused",shared=True,paused=True)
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
        self.assertTrue(self.run_action("status","producer","p9")["hasSavedProfile"])

    def test_warm_parallel_and_sleep(self):
        roles = ["editor", "producer"]
        for role in roles:
            self.run_action("open", role, url=self.origin+"/read")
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
        self.run_action("sleep")
        self.assertFalse(self.run_action("screenshot", onlyIfAwake=True)["awake"])
        self.assertTrue(self.run_action("status", "producer")["awake"])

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


if __name__ == "__main__":
    unittest.main()
