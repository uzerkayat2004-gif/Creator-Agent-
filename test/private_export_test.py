"""Private package scope and recovery; also run by tool/verify_private_export.py."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path, PureWindowsPath
import shutil
import stat
import subprocess
import sys
import tempfile
from threading import Barrier, Event
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from production_visuals_test import ITEM, PROJECT, ROOT, SCOPE, invoke

sys.path.insert(0, str(ROOT / "toolkit"))
import packages


REQUEST = dict(
    stage=True,
    exportKey="a" * 64,
    variants=[
        dict(destination="x", accountRef="demo", text="A", revision=1, format="post")
    ],
)


class PrivateExportTests(unittest.TestCase):
    def setUp(self):
        (ROOT / "build").mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="export café ")
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.root = self.base / PROJECT
        self.item = self.root / "production" / ITEM

    def build(self, root=None):
        root = root or self.root
        result = invoke(root, "package_build", projectId=root.name, **REQUEST)
        self.assertTrue(result["ok"], result)
        return root / result["path"], result

    def test_windows_namespace_identity(self):
        identity = packages._windows_identity
        for leaf in ("state.json", "field-notes", "a" * 64 + ".receipt"):
            drive = "E:\\two words\\café\\" + leaf
            unc = "\\\\server\\share\\café\\" + leaf
            self.assertEqual(identity(drive), identity("\\\\?\\" + drive))
            self.assertEqual(identity(unc), identity("\\\\?\\UNC\\" + unc[2:]))
            self.assertNotEqual(identity(drive), identity(unc))
            self.assertNotEqual(identity(drive), identity("F:" + drive[2:]))
            self.assertNotEqual(identity(unc), identity(unc.replace("share", "other")))
        for path in (
            r"E:relative", r"\rooted", r"\\.\E:\project", r"\\.\pipe\name",
            r"\\?\GLOBALROOT\Device\HarddiskVolume1\project",
            r"\\?\Volume{1234}\project", r"\\?\E:\a\..\b", r"\\?\E:\folder.",
            r"\\?\E:\file:stream", r"\\?\E:\CON", r"\\?\UNC\server",
        ):
            with self.subTest(path=path), self.assertRaises(packages.MediaStageError):
                identity(path)

    def test_existing_drive_path_may_resolve_with_extended_prefix(self):
        original = PureWindowsPath(r"E:\studio\production\field-notes\state.json")
        resolved = PureWindowsPath("\\\\?\\" + str(original))
        info = SimpleNamespace(st_mode=stat.S_IFREG, st_file_attributes=0)
        with patch.object(PureWindowsPath, "lstat", create=True, return_value=info), \
                patch.object(PureWindowsPath, "resolve", create=True) as resolve:
            resolve.return_value = resolved
            self.assertTrue(packages._checked(original))
            resolve.assert_called_once_with(strict=True)
            resolve.return_value = resolved.parent.parent / "other" / original.name
            with self.assertRaises(packages.MediaStageError):
                packages._checked(original)

    def test_missing_suffix_never_resolved_and_directory_race_rechecked(self):
        self.root.mkdir()
        original = Path.resolve
        mkdir = Path.mkdir
        raced = []

        def strict_only(path, strict=False):
            self.assertTrue(strict)
            return original(path, strict=True)

        def concurrent_creation(path, *args, **kwargs):
            if path == self.item and not raced:
                raced.append(path)
                mkdir(path)
            mkdir(path, *args, **kwargs)

        with patch.object(Path, "resolve", strict_only), patch.object(
            Path, "mkdir", concurrent_creation
        ):
            self.assertEqual(packages.production_dir(SCOPE, self.root), self.item)
            self.assertEqual(packages._folder(SCOPE, self.root), self.item / "packages")
        self.assertEqual(raced, [self.item])

    def test_simultaneous_first_export(self):
        # Synchronize first use and surface worker exceptions in the test only.
        start = Barrier(4)

        def export():
            start.wait(timeout=30)
            return packages.package_build({**SCOPE, **REQUEST}, self.root)

        with ThreadPoolExecutor(max_workers=4) as pool:
            results = [pool.submit(export) for _ in range(4)]
            first, *others = [task.result() for task in results]
        self.assertEqual(others, [first] * 3)
        part = self.root / first["path"]
        self.assertEqual(list(part.parent.iterdir()), [part])
        self.assertEqual(hashlib.sha256(part.read_bytes()).hexdigest(), first["sha256"])

    @unittest.skipUnless(os.name == "nt", "Windows export serialization only")
    def test_same_export_waits_before_first_directory_check(self):
        entered, release, competing, overlap = Event(), Event(), Event(), Event()
        folder = packages._folder

        def pause_first(args, root):
            if not entered.is_set():
                entered.set()
                self.assertTrue(release.wait(timeout=10))
            elif not release.is_set():
                overlap.set()
            return folder(args, root)

        def export():
            if entered.is_set():
                competing.set()
            return packages.package_build({**SCOPE, **REQUEST}, self.root)

        with patch.object(packages, "_folder", pause_first), ThreadPoolExecutor(2) as pool:
            first = pool.submit(export)
            try:
                self.assertTrue(entered.wait(timeout=5))
                second = pool.submit(export)
                self.assertTrue(competing.wait(timeout=5))
                self.assertFalse(overlap.wait(timeout=0.5))
            finally:
                release.set()
            self.assertEqual(first.result(), second.result())

    def test_non_symlink_reparse_point_is_refused(self):
        info = SimpleNamespace(
            st_mode=stat.S_IFDIR, st_file_attributes=stat.FILE_ATTRIBUTE_REPARSE_POINT
        )
        with patch.object(Path, "lstat", return_value=info):
            with self.assertRaises(packages.MediaStageError):
                packages.production_dir(SCOPE, self.root)

    def test_long_paths_and_independent_projects(self):
        parent = self.base
        if os.name == "nt" and not str(parent).startswith("\\\\?\\"):
            # Exercise extended paths even on machines with MAX_PATH enforced.
            parent = Path("\\\\?\\" + str(parent))
        deep = parent / ("a" * 90)
        deep.mkdir()
        self.addCleanup(shutil.rmtree, deep)
        base = deep / ("b" * 90) / ("c" * 80)
        roots = [base / PROJECT, base / "another"]
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.build, roots))
        for root, (part, result) in zip(roots, results):
            self.assertGreater(len(str(part)), 260)
            self.assertEqual(result["manifest"]["projectId"], root.name)
            self.assertEqual(list(part.parent.iterdir()), [part])
            self.assertEqual(part.suffix, ".part")
            with zipfile.ZipFile(part) as archive:
                self.assertIsNone(archive.testzip())
            original = part.read_bytes()
            self.assertEqual(hashlib.sha256(original).hexdigest(), result["sha256"])
            final = part.rename(part.with_suffix(".zip"))
            when = final.stat().st_mtime_ns
            self.assertEqual(self.build(root)[0], final)
            self.assertEqual(final.stat().st_mtime_ns, when)
            self.assertEqual(final.read_bytes(), original)
            self.assertEqual(list(final.parent.iterdir()), [final])

    def test_interrupted_on_either_side_of_rename(self):
        worker = """
import json, os, sys
from pathlib import Path
sys.path.insert(0, str(Path.cwd()))
import packages

replace = Path.replace
def interrupt(source, target):
    if sys.argv[2] == 'after':
        replace(source, target)
    os._exit(42)

Path.replace = interrupt
packages.package_build(json.load(sys.stdin), Path(sys.argv[1]))
"""
        for moment in ("before", "after"):
            root = self.base / moment / PROJECT
            stopped = subprocess.run(
                [sys.executable, "-c", worker, str(root), moment],
                cwd=ROOT / "toolkit",
                text=True,
                input=json.dumps({**SCOPE, **REQUEST}),
                timeout=30,
            )
            self.assertEqual(stopped.returncode, 42)
            folder = root / "production" / ITEM / "packages"
            (leftover,) = folder.iterdir()
            self.assertEqual(leftover.suffix, ".writing" if moment == "before" else ".part")
            when = leftover.stat().st_mtime_ns
            part, result = self.build(root)
            self.assertEqual(list(folder.iterdir()), [part])
            self.assertEqual(result["sha256"], hashlib.sha256(part.read_bytes()).hexdigest())
            if moment == "after":
                self.assertEqual(part.stat().st_mtime_ns, when)

    def symlink(self, link, target, directory=False):
        try:
            link.symlink_to(target, target_is_directory=directory)
        except OSError as exc:
            if getattr(exc, "winerror", None) == 1314:
                self.skipTest("Creating symlinks requires Windows privileges")
            raise

    def assert_refused(self):
        result = invoke(self.root, "package_build", **REQUEST)
        self.assertEqual(result["code"], "rights", result)
        self.assertNotIn(str(self.base), json.dumps(result))

    def test_symlink_root_and_dangling_receipt(self):
        other = self.base / "other" / PROJECT
        other.mkdir(parents=True)
        self.symlink(self.root, other, directory=True)
        self.assert_refused()
        self.assertEqual(list(other.iterdir()), [])
        self.root.unlink()
        state = self.item / "export-state"
        state.mkdir(parents=True)
        self.symlink(state / (REQUEST["exportKey"] + ".receipt"), other / "missing")
        self.assert_refused()
        self.assertEqual(list(other.iterdir()), [])

    def test_recheck_before_promoting(self):
        write = packages._write_package
        other = self.base / "outside"

        def redirect(args, root, temp, *inputs):
            manifest = write(args, root, temp, *inputs)
            self.symlink(temp.with_suffix(".part"), other)
            return manifest

        with patch.object(packages, "_write_package", redirect):
            with self.assertRaises(packages.MediaStageError):
                packages.package_build({**SCOPE, **REQUEST}, self.root)
        self.assertFalse(other.exists())
        (link,) = (self.item / "packages").iterdir()
        self.assertTrue(link.is_symlink())

    def test_recheck_before_writing(self):
        other = self.base / "outside"
        other.mkdir()
        folder = self.item / "packages"

        def redirect(args, root):
            folder.rmdir()
            self.symlink(folder, other, directory=True)
            return {}, {}, {}

        with patch.object(packages, "_inputs", redirect):
            with self.assertRaises(packages.MediaStageError):
                packages.package_build({**SCOPE, **REQUEST}, self.root)
        self.assertEqual(list(other.iterdir()), [])

    @unittest.skipUnless(os.name == "nt", "Windows junctions only")
    def test_real_junction_at_item(self):
        import _winapi

        other = self.base / "other"
        other.mkdir()
        self.item.parent.mkdir(parents=True)
        _winapi.CreateJunction(str(other), str(self.item))
        self.addCleanup(self.item.rmdir)
        self.assert_refused()
        self.assertEqual(list(other.iterdir()), [])
