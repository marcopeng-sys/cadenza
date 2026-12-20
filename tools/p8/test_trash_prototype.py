"""Host-only P8 proof. It acts solely on fixtures it creates in a temp directory.
Not an iPod tool; not included in the app build.
"""
import hashlib
import os
from pathlib import Path
import stat
import tempfile
import unittest
import fcntl

AUDIO = {".mp3", ".flac", ".m4a", ".wav", ".opus"}


def identity(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns)


class FixtureTrash:
    def __init__(self, sandbox):
        self.sandbox = sandbox
        self.live = sandbox / "Music"
        self.trash = sandbox / ".Trash"
        self.live.mkdir(mode=0o700)
        self.trash.mkdir(mode=0o700)
        self.directories = {p: p.lstat() for p in (self.live, self.trash)}
        self.lock = os.open(sandbox / ".lock", os.O_CREAT | os.O_EXCL | os.O_RDWR, 0o600)

    def close(self):
        os.close(self.lock)

    @staticmethod
    def check_name(name):
        p = Path(name)
        if not name or p.name != name or name.startswith(".") or p.suffix.lower() not in AUDIO:
            raise ValueError("expected a simple audio filename")

    def transfer(self, name, queue_paths, *, restore=False):
        self.check_name(name)
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        try:
            for p, expected in self.directories.items():
                current = p.lstat()
                if not stat.S_ISDIR(current.st_mode) or (current.st_dev, current.st_ino) != (expected.st_dev, expected.st_ino):
                    raise ValueError("fixture directories changed")
            live = self.live / name
            trash = self.trash / name
            if not restore and (queue_paths is None or live in queue_paths):
                raise ValueError("queue unknown or fixture in use")
            src, dst = (trash, live) if restore else (live, trash)
            saved = src.lstat()
            if not stat.S_ISREG(saved.st_mode) or saved.st_nlink != 1:
                raise ValueError("expected a regular single-link fixture")
            # Do not overwrite a destination. Both locations are in one private
            # sandbox. Install the second name before removing the first.
            os.link(src, dst, follow_symlinks=False)
            if identity(src.lstat()) != identity(saved) or identity(dst.lstat()) != identity(saved):
                raise RuntimeError("uncertain state; no unlink attempted")
            src.unlink()
        finally:
            fcntl.flock(self.lock, fcntl.LOCK_UN)


class TrashProof(unittest.TestCase):
    def setUp(self):
        holder = tempfile.TemporaryDirectory(prefix="cadenza-p8-fixtures-")
        self.addCleanup(holder.cleanup)
        self.store = FixtureTrash(Path(holder.name))
        self.addCleanup(self.store.close)
        self.name = "P8-Test.mp3"
        self.live = self.store.live / self.name
        self.trash = self.store.trash / self.name
        self.live.write_bytes(b"FAKE AUDIO FOR P8 TEST ONLY")
        self.digest = self.sha(self.live)

    @staticmethod
    def sha(p):
        return hashlib.sha256(p.read_bytes()).digest()

    def test_remove_restore_preserve_bytes_and_inode(self):
        ino = self.live.stat().st_ino
        self.store.transfer(self.name, ())
        self.assertFalse(self.live.exists())
        self.assertEqual(self.sha(self.trash), self.digest)
        self.assertEqual(self.trash.stat().st_ino, ino)
        self.store.transfer(self.name, None, restore=True)
        self.assertEqual(self.sha(self.live), self.digest)
        self.assertEqual(self.live.stat().st_ino, ino)
        self.assertFalse(self.trash.exists())

    def test_restore_refuses_occupied_destination(self):
        self.store.transfer(self.name, ())
        self.live.write_bytes(b"new file")
        with self.assertRaises(FileExistsError):
            self.store.transfer(self.name, None, restore=True)
        self.assertEqual(self.live.read_bytes(), b"new file")
        self.assertEqual(self.sha(self.trash), self.digest)

    def test_remove_refuses_occupied_destination(self):
        self.trash.write_bytes(b"previous fixture")
        with self.assertRaises(FileExistsError):
            self.store.transfer(self.name, ())
        self.assertEqual(self.sha(self.live), self.digest)
        self.assertEqual(self.trash.read_bytes(), b"previous fixture")

    def test_unknown_queue(self):
        with self.assertRaises(ValueError):
            self.store.transfer(self.name, None)
        self.assertTrue(self.live.exists())

    def test_track_in_queue_even_if_not_playing(self):
        with self.assertRaises(ValueError):
            self.store.transfer(self.name, (self.live,))
        self.assertTrue(self.live.exists())

    def test_symlink_not_followed(self):
        other = self.store.sandbox / "outside.mp3"
        other.write_bytes(b"outside Music")
        self.live.unlink()
        self.live.symlink_to(other)
        with self.assertRaises(ValueError):
            self.store.transfer(self.name, ())
        self.assertEqual(other.read_bytes(), b"outside Music")

    def test_hardlinks_refused(self):
        (self.store.sandbox / "extra.mp3").hardlink_to(self.live)
        with self.assertRaises(ValueError):
            self.store.transfer(self.name, ())
        self.assertTrue(self.live.exists())

    def test_invalid_names_and_formats(self):
        for name in ("../P8-Test.mp3", "/tmp/P8-Test.mp3", ".P8-Test.mp3", "test.txt", ""):
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.store.transfer(name, ())
        self.assertEqual(self.sha(self.live), self.digest)

    def test_directory_replacement(self):
        self.store.trash.rmdir()
        self.store.trash.symlink_to(self.store.live, target_is_directory=True)
        with self.assertRaises(ValueError):
            self.store.transfer(self.name, ())
        self.assertEqual(self.sha(self.live), self.digest)

    def test_interrupted_duplicate_preserves_both(self):
        os.link(self.live, self.trash)
        with self.assertRaises(ValueError):
            self.store.transfer(self.name, ())
        self.assertEqual(self.sha(self.live), self.digest)
        self.assertEqual(self.sha(self.trash), self.digest)


if __name__ == "__main__":
    unittest.main(verbosity=2)
