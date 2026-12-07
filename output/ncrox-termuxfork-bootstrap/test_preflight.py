#!/usr/bin/env python3
"""Host-only checks for the isolated bootstrap recipe; does not build Termux."""
import json
import tempfile
import unittest
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent


class ConfigTests(unittest.TestCase):
    def test_identity_and_pins(self):
        cfg = json.loads((HERE / "config.json").read_text())
        self.assertEqual(cfg["app_id"], "org.ncrox.termuxfork")
        self.assertEqual(cfg["architecture"], "aarch64")
        self.assertEqual(cfg["package_manager"], "apt")
        self.assertEqual(cfg["bootstrap_packages"], ["git"])
        self.assertEqual(len(cfg["termux_packages_source"]["commit"]), 40)
        self.assertIsNone(cfg["custom_apt_repository"]["url"])
        self.assertEqual(cfg["apk_signing"]["status"], "not performed")

    def test_workflow_has_no_publish_or_sign_step(self):
        text = (HERE / "workflow.yml").read_text()
        self.assertIn("workflow_dispatch:", text)
        self.assertIn("--architectures aarch64 --packages-post-additional git", text)
        self.assertNotIn("--add git", text)
        self.assertNotIn("--add git -f", text)
        self.assertIn("fb44d31f3445d7efd2cee6dada47aa19401c1329", text)
        self.assertIn("actions/upload-artifact@v4", text)
        self.assertNotIn("gh release", text)
        self.assertNotIn("apksigner", text)
        self.assertNotIn("secrets.", text)

    def test_workflow_stages_from_expected_builder_output(self):
        text = (HERE / "workflow.yml").read_text()
        self.assertIn('"org.ncrox.termuxfork"', text)
        self.assertIn('"$RUNNER_TEMP/termux-packages/bootstrap-aarch64.zip"', text)
        self.assertIn("packages/git/build.sh", text)
        self.assertIn("--packages-post-additional)", text)

    def test_sanitizer_strips_official_sources_and_keeps_git(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("sanitize_bootstrap", HERE / "sanitize_bootstrap.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "input.zip"
            out = Path(tmp) / "out.zip"
            with zipfile.ZipFile(src, "w") as zf:
                zf.writestr("bin/git", b"test binary")
                zf.writestr("etc/apt/sources.list", b"deb https://packages.termux.dev/apt/termux-main stable main\n")
                zf.writestr("etc/apt/sources.list.d/official.list", b"deb https://packages-cf.termux.dev/apt/termux-main stable main\n")
                zf.writestr("etc/profile", b"export PATH=/bin")
            mod.sanitize(src, out)
            with zipfile.ZipFile(out) as zf:
                names = {mod.canonical(n) for n in zf.namelist()}
                self.assertIn("bin/git", names)
                self.assertIn("etc/profile", names)
                self.assertIn("etc/apt/sources.list", names)
                self.assertEqual(zf.read("etc/apt/sources.list"), b"")
                self.assertFalse(any(n.startswith("etc/apt/sources.list.d/") for n in names))
                self.assertIsNone(zf.testzip())


if __name__ == "__main__":
    unittest.main()
