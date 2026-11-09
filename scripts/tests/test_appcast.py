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
            meta = dict(channel=channel, version="1.2.3", build="42", app_name="Broccoli",
                        tag=f"{channel}-v1.2.3-build42")
            root = ET.fromstring(module.appcast(meta, "signature", 100))
            self.assertEqual(root.findtext(f"channel/item/{{{module.SPARKLE}}}version"), "42")
            enclosure = root.find("channel/item/enclosure")
            self.assertIn(f'/{meta["tag"]}/{meta["tag"]}.zip', enclosure.get("url"))
            self.assertEqual(enclosure.get(f"{{{module.SPARKLE}}}edSignature"), "signature")

    def testCrossChannelReleaseCannotBePublishedAsAnUpdate(self):
        with self.assertRaises(ValueError):
            module.appcast(dict(channel="public", version="1", build="2", tag="dev-v1-build2"), "s", 5)


if __name__ == "__main__":
    unittest.main()
