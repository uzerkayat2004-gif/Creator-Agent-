import json
import re
import sys
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "toolkit"))
import creator_toolkit as kit


def captions(shots):
    page, total = kit._build_hyperframes_html("Bridge", shots)
    found = re.search(r"\[\{\"index\".*?\}\]", page, re.S)
    return json.loads(found[0]), total


class Revision(unittest.TestCase):
    def test_shortening_the_opening_moves_every_later_caption(self):
        """VID-04"""
        shots = [
            {"durationSec": 6, "caption": "The map"},
            {"durationSec": 4, "caption": "The bridge"},
            {"durationSec": 5, "caption": "The wind"},
        ]
        before, long = captions(shots)
        after, short = captions([{**shots[0], "durationSec": 4}, *shots[1:]])
        self.assertEqual(long - short, 2)
        self.assertEqual([c["start"] for c in before], [0, 6, 10])
        self.assertEqual([c["start"] for c in after], [0, 4, 8])
        self.assertEqual([c["caption"] for c in after], [c["caption"] for c in before])

    def test_exact_public_source_does_not_follow_redirects(self):
        source = "https://source.example/approved"
        with patch.object(kit, "is_safe_public_url", return_value=(True, source)) as validate:
            with patch.object(kit.urllib.request, "build_opener") as opener:
                opener.return_value.open.side_effect = HTTPError(
                    source, 302, "Moved", {"Location": "https://other.example/"}, None
                )
                result = kit.web_fetch({"url": source, "exactPublicSource": True}, Path("."))
        self.assertFalse(result["ok"])
        self.assertIn("outside the approved source scope", result["error"])
        validate.assert_called_once_with(source)
        opener.return_value.open.assert_called_once()


if __name__ == "__main__":
    unittest.main()
