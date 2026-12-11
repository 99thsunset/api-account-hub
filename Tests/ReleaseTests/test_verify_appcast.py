import pathlib
import subprocess
import sys
import tempfile
import unittest


SCRIPT = pathlib.Path(__file__).resolve().parents[2] / "scripts" / "verify-appcast.py"
ASSET_URL = "https://github.com/99thsunset/api-account-hub/releases/download/v1.1.3/APIAccountHub-1.1.3-arm64.zip"


class VerifyAppcastTests(unittest.TestCase):
    def verify(self, critical="", require_critical=False, older_item="", version="1.1.3", build="5", asset_url=ASSET_URL):
        feed = f"""<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>{older_item}<item>
            <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
            <sparkle:version>{build}</sparkle:version>
            {critical}
            <sparkle:releaseNotesLink>https://example.test/notes.md</sparkle:releaseNotesLink>
            <enclosure url="{asset_url}" length="123" sparkle:edSignature="test-signature" />
          </item></channel>
        </rss>"""
        with tempfile.TemporaryDirectory() as directory:
            appcast = pathlib.Path(directory) / "appcast.xml"
            appcast.write_text(feed, encoding="utf-8")
            command = [sys.executable, str(SCRIPT), str(appcast), "1.1.3", "5", ASSET_URL]
            if require_critical:
                command.append("--require-critical")
            return subprocess.run(command, text=True, capture_output=True, check=False)

    def test_existing_noncritical_feeds_remain_valid_without_policy_flag(self):
        result = self.verify()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "test-signature")

    def test_critical_release_is_accepted(self):
        result = self.verify("<sparkle:criticalUpdate />", require_critical=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_critical_release_rejects_missing_or_limited_marker(self):
        for marker in ("", '<sparkle:criticalUpdate sparkle:version="3" />'):
            with self.subTest(marker=marker):
                result = self.verify(marker, require_critical=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("critical for all previous versions", result.stderr)

    def test_older_critical_item_does_not_satisfy_current_release_policy(self):
        result = self.verify(require_critical=True, older_item="""<item>
          <sparkle:shortVersionString>1.1.2</sparkle:shortVersionString>
          <sparkle:version>4</sparkle:version><sparkle:criticalUpdate />
        </item>""")
        self.assertNotEqual(result.returncode, 0)

    def test_release_identity_and_archive_url_must_match(self):
        for overrides in ({"version": "1.1.2"}, {"build": "4"}, {"asset_url": "https://example.test/other.zip"}):
            with self.subTest(overrides=overrides):
                result = self.verify("<sparkle:criticalUpdate />", require_critical=True, **overrides)
                self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
