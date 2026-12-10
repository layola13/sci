#!/usr/bin/env python3
"""Miniature ABI catalogs exercise drift detection; no program is executed."""
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import surface_ledger as l
from verify_receipts import same_names


class CoverageDiscipline(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory(dir=os.environ.get("TMPDIR", os.getcwd()))
        self.addCleanup(self.tmp.cleanup)
        r = Path(self.tmp.name)
        rt = r / "src/runtime"
        (rt / "sa_std_windows").mkdir(parents=True)
        (r / "tools/policy").mkdir(parents=True)
        self.header = rt / "sa_std.h"
        self.header.write_text("int sa_std_fs_example(void);\n")
        self.native = rt / "fs.zig"
        self.native.write_text("pub export fn sa_std_fs_example() i32 {return 0;}\n")
        (rt / "unit_test_root.zig").write_text("pub export fn sa_std_fs_fixture() i32 {return 0;}\n")
        (rt / "sa_std_windows/fs.zig").write_text(self.native.read_text())
        (r / "tools/policy/fixture.sh").write_text("echo ordinary-fixture\n")
        p = patch.multiple(l, ROOT=r, RUNTIME=rt, CASES={}, EVIDENCE=[])
        self.addCleanup(p.stop)
        p.start()

    def test_unreviewed_is_default_and_test_stubs_are_not_exports(self):
        h, src = l.scan()
        self.assertEqual(h, {"sa_std_fs_example"})
        self.assertEqual(set(src), h)
        self.assertEqual(src["sa_std_fs_example"]["windows"], {"sa_std_windows/fs.zig"})
        self.assertIn("\tunreviewed\t-", l.materialize(h, src))

    def test_new_declarations_and_unheaded_exports_change_the_ledger(self):
        baseline = l.materialize(*l.scan())
        with self.header.open("a") as f:
            f.write("int sa_std_fs_new(void);\n")
        with self.native.open("a") as f:
            f.write("pub export fn sa_std_net_other() i32 {return 0;}\n")
        fresh = l.materialize(*l.scan())
        self.assertNotEqual(baseline, fresh)
        self.assertIn("sa_std_fs_new\tyes\t-\t-\tunreviewed", fresh)
        self.assertIn("sa_std_net_other\tno\tfs.zig\t-\tunreviewed", fresh)

    def test_reviewed_function_or_fixture_drift_invalidates_its_stamp(self):
        l.claim("host-gate-tested", "fixture.sh", "sa_std_fs_example")
        baseline = l.materialize(*l.scan())
        self.native.write_text(self.native.read_text().replace("return 0", "return 1"))
        changed = l.materialize(*l.scan())
        self.assertNotEqual(baseline, changed)
        (l.ROOT / "tools/policy/fixture.sh").write_text("echo another-fixture\n")
        self.assertNotEqual(changed, l.materialize(*l.scan()))

    def test_new_ambient_entry_is_visible_and_unreviewed(self):
        for name in ("sa_deno_env_example", "sa_std_process_example", "sa_pty_example", "sa_std_pidfd_example"):
            with self.header.open("a") as f: f.write(f"int {name}(void);\n")
            with self.native.open("a") as f: f.write(f"pub export fn {name}() i32 {{return 0;}}\n")
        fresh = l.materialize(*l.scan())
        for name in ("sa_deno_env_example", "sa_std_process_example", "sa_pty_example", "sa_std_pidfd_example"):
            self.assertIn(name + "\tyes\tfs.zig\t-\tunreviewed", fresh)

    def test_known_unheaded_exception_is_exact_and_never_hides_a_missing_symbol(self):
        public = {"sa_env_example"}
        full = public | l.KNOWN_LINUX_UNHEADED
        self.assertTrue(l.matches_known_linux_gap(public, full, full))
        self.assertFalse(l.matches_known_linux_gap(public, full, full-public))
        self.assertFalse(l.matches_known_linux_gap(public, full-{"sa_deno_pid"}, full-{"sa_deno_pid"}))
        self.assertFalse(l.matches_known_linux_gap(public, full|{"sa_env_extra"}, full|{"sa_env_extra"}))

    def test_nonexistent_claim_is_rejected(self):
        l.claim("host-gate-tested", "fixture.sh", "sa_std_fs_unknown")
        with self.assertRaisesRegex(ValueError, "missing reviewed"):
            l.materialize(*l.scan())


class NamedReceipts(unittest.TestCase):
    def test_missing_or_duplicate_cannot_pass(self):
        for names in [[], ["a"], ["a", "a"]]:
            with self.assertRaises(ValueError):
                same_names({"a", "b"}, names)

    def test_known_skip_cannot_also_be_counted_as_a_pass(self):
        same_names({"a", "b"}, ["a"], ["b"], ["b"])
        with self.assertRaises(ValueError):
            same_names({"a", "b"}, ["a", "b"], ["b"], ["b"])
        with self.assertRaises(ValueError):
            same_names({"a", "b"}, ["a"], ["b"])


if __name__ == "__main__":
    unittest.main()
