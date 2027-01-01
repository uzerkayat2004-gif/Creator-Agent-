"""No external traffic. Exercise the actual Chromium composer and dashboard parser."""
import hashlib
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'toolkit'))
import browser_service as b


class OwnerDashboards(unittest.TestCase):
    def test_only_numbers_from_dashboard_cards(self):
        raw = "Menu\n" * 40 + "Views\n1,240\nWatch time (hours)\n42.5\nContact\nsomeone@example.com\nFollowers: 13K\nStudy 101\nRandom 400\n"
        self.assertEqual(b.dashboard_figures(raw), ["Views: 1,240", "Watch time (hours): 42.5", "Followers: 13K"])
        self.assertFalse(b.dashboard_figures("Subscribe to Premium\n17.00\nSign in"))
        self.assertFalse(b._dashboard_url("x", "https://x.com/i/premium_sign_up"))
        self.assertFalse(b._dashboard_url("linkedin", "https://www.linkedin.com/feed/"))
        self.assertTrue(b._dashboard_url("youtube", "https://studio.youtube.com/channel/UC123"))

    def test_no_model_access_to_owner_actions(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = b.BrowserManager(Path(tmp))
            try:
                for action in ("prepare_post","sync_analytics"):
                    result = m.dispatch({"fromAgent": True, "shared": True, "action":action, "confirmed":True, "site":"x"})
                    self.assertFalse(result.get("ok"))
                self.assertFalse(m.dispatch({"action":"prepare_post", "shared":True,"site":"x"}).get("ok"))
            finally:
                m.shutdown()

    def test_staging_on_intercepted_browser_pages(self):
        from playwright.sync_api import sync_playwright
        with sync_playwright() as pw, tempfile.TemporaryDirectory() as td:
            browser=pw.chromium.launch(executable_path=b.find_chromium_exe(),headless=True)
            try:
                page=browser.new_page()
                page.route("**/*",lambda r:r.fulfill(content_type="text/html",body="""
                <button onclick="document.body.dataset.posted=1">Publish</button>
                <button>Start a post</button><div role="dialog"><div class="ql-editor" contenteditable="true"></div></div>
                <div data-testid="tweetTextarea_0" contenteditable="true"></div>
                <input type="file" data-testid="fileInput">"""))
                for site in ("linkedin","x"):
                    page.goto(b.COMPOSERS[site])
                    self.assertTrue(b._stage_draft(page,site,"Private test"))
                    self.assertFalse(b._stage_draft(page,site,"Do not overwrite"))
                    self.assertIsNone(page.locator("body").get_attribute("data-posted"))
                media=Path(td)/"demo.png"
                media.write_bytes(b"synthetic")
                req={"path":str(media),"sha256":hashlib.sha256(media.read_bytes()).hexdigest()}
                self.assertFalse(b._stage_media(page,"x",req))
                req["confirmed"]=True
                self.assertTrue(b._stage_media(page,"x",req))
                media.write_bytes(b"changed")
                self.assertFalse(b._stage_media(page,"x",req))
                page.goto("https://example.org/")
                self.assertFalse(b._stage_draft(page,"x","Never here"))
            finally:
                browser.close()


if __name__ == "__main__":
    unittest.main()
