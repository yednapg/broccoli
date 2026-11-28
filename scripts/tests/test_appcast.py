import importlib.util
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location("appcast", Path(__file__).resolve().parents[1] / "ci/make-appcast.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class AppcastTests(unittest.TestCase):
    def testFeedsKeepTheirChannelAndNumericBuild(self):
        for channel in ("public", "develop"):
            display = "1.2.3" + ("-develop.4" if channel == "develop" else "")
            meta = dict(channel=channel, version="1.2.3", display_version=display, build="42", app_name="Broccoli",
                        tag=f"v{display}")
            root = ET.fromstring(module.appcast(meta, "signature", 100))
            self.assertEqual(root.findtext(f"channel/item/{{{module.SPARKLE}}}version"), "42")
            self.assertEqual(root.findtext(f"channel/item/{{{module.SPARKLE}}}shortVersionString"), display)
            enclosure = root.find("channel/item/enclosure")
            self.assertEqual(enclosure.get("url"),
                             f'https://github.com/yednapg/broccoli/releases/download/{meta["tag"]}/{meta["tag"]}.zip')
            self.assertEqual(enclosure.get(f"{{{module.SPARKLE}}}edSignature"), "signature")

    def testCrossChannelReleaseCannotBePublishedAsAnUpdate(self):
        with self.assertRaises(ValueError):
            module.appcast(dict(channel="public", version="1", build="2", tag="dev-v1-build2"), "s", 5)
        for channel, display in (("public", "1.2.3-develop.1"), ("develop", "1.2.3"), ("preview", "1.2.3-preview")):
            with self.assertRaises(ValueError):
                module.appcast(dict(channel=channel, version="1.2.3", display_version=display, build="2",
                                    tag=f"v{display}", app_name="Broccoli"), "s", 5)


if __name__ == "__main__":
    unittest.main()
