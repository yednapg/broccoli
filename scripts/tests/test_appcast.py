import importlib.util
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location("appcast", Path(__file__).resolve().parents[1] / "ci/make-appcast.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class AppcastTests(unittest.TestCase):
    def testFeedsKeepTheirChannelAndNumericBuild(self):
        for channel in ("public", "beta", "dev"):
            display = "1.2.3" + (f"-{channel}" if channel != "public" else "")
            meta = dict(channel=channel, version="1.2.3", display_version=display, build="42", app_name="Broccoli",
                        tag=f"v{display}-build42")
            root = ET.fromstring(module.appcast(meta, "signature", 100))
            self.assertEqual(root.findtext(f"channel/item/{{{module.SPARKLE}}}version"), "42")
            self.assertEqual(root.findtext(f"channel/item/{{{module.SPARKLE}}}shortVersionString"), display)
            enclosure = root.find("channel/item/enclosure")
            self.assertIn(f'/{meta["tag"]}/{meta["tag"]}.zip', enclosure.get("url"))
            self.assertEqual(enclosure.get(f"{{{module.SPARKLE}}}edSignature"), "signature")

    def testCrossChannelReleaseCannotBePublishedAsAnUpdate(self):
        with self.assertRaises(ValueError):
            module.appcast(dict(channel="public", version="1", build="2", tag="dev-v1-build2"), "s", 5)


if __name__ == "__main__":
    unittest.main()
