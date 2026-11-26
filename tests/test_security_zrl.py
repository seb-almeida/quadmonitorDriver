"""Bounded offline ZRL regressions independent of existing parity corpus."""
import ctypes
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests/support"))
import jpeg_codec as jc
from frame_protocol import validate_frame


def zrl_frame(target, start, four_runs=False):
    writer = jc.BitWriter()
    for index, (_, luma) in enumerate(jc.MCU_BLOCKS):
        dc, ac = (jc.ENC_DCL, jc.ENC_ACL) if luma else (jc.ENC_DCC, jc.ENC_ACC)
        writer.put(*dc[0])
        if index == target:
            for _ in range(1, start):
                writer.put(*ac[1]); writer.put(1, 1)
            for _ in range(4 if four_runs else 1):
                writer.put(*ac[0xf0])
        else:
            writer.put(*ac[0])
    writer.flush_zero()
    payload = bytes(writer.out) + b"\xff\xd9"
    payload += b"\0" * (-len(payload) % 4)
    body = jc.make_header(0, len(payload), end=True) + payload
    fill = 128 - len(body) % 128
    return body + b"\xff\xd9\xff\xff" * (fill // 4) + b"\0"


class SecurityZRLTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        scratch = Path.home() / ".hermes/cache/scratch"
        scratch.mkdir(parents=True, exist_ok=True)
        cls.temp = tempfile.TemporaryDirectory(prefix="quad-zrl-regression.", dir=scratch)
        cls.addClassCleanup(cls.temp.cleanup)
        directory = Path(cls.temp.name)
        source = ROOT / "App/Sources/CFrameEncoder"
        environment = dict(os.environ, TMPDIR=str(directory))
        common = ["clang", "-O2", "-Wall", "-Wextra", "-I" + str(source / "include")]
        subprocess.run(common + [str(ROOT / "tests/native_zrl_regression.c"),
            str(source / "FrameValidator.c"), "-o", str(directory / "native_zrl")],
            check=True, env=environment, timeout=30)
        cls.native_result = subprocess.run([str(directory / "native_zrl")], check=True,
            capture_output=True, text=True, env=environment, timeout=10).stdout.strip()
        flags = ["-dynamiclib"] if sys.platform == "darwin" else ["-shared", "-fPIC", "-pthread"]
        library = directory / "validator.dylib"
        subprocess.run(common + flags + [str(source / "FrameValidator.c"), "-o", str(library)],
            check=True, env=environment, timeout=30)
        cls.library = ctypes.CDLL(str(library))
        cls.function = cls.library.racer_validate_frame
        cls.function.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_uint32,
            ctypes.c_uint32, ctypes.c_int, ctypes.c_void_p, ctypes.c_size_t]
        cls.function.restype = ctypes.c_ssize_t

    def native(self, data, width=32, height=8):
        count = (width // 32) * (height // 8)
        output = (ctypes.c_uint16 * (count + 2))()
        output[0], output[count + 1] = 0xa55a, 0x5aa5
        result = self.function(data, len(data), width, height, 1,
            ctypes.byref(output, ctypes.sizeof(ctypes.c_uint16)), count)
        self.assertEqual((output[0], output[count + 1]), (0xa55a, 0x5aa5))
        return result

    def test_native_standalone_regressions(self):
        self.assertIn("204 native ZRL regressions passed", self.native_result)
        print(self.native_result)

    def test_exact_finish_at_64_remains_valid_for_every_block(self):
        for block in range(12):
            with self.subTest(block=block):
                data = zrl_frame(block, 48)
                self.assertEqual(validate_frame(data, 32, 8, True), [0])
                self.assertEqual(self.native(data), 1)

    def test_all_overruns_and_original_four_zrl_rejected(self):
        for block in range(12):
            for start in range(49, 64):
                with self.subTest(block=block, start=start):
                    data = zrl_frame(block, start)
                    with self.assertRaisesRegex(ValueError, "ZRL run exceeds block"):
                        validate_frame(data, 32, 8, True)
                    self.assertEqual(self.native(data), -1)
            data = zrl_frame(block, 1, four_runs=True)
            with self.assertRaisesRegex(ValueError, "ZRL run exceeds block"):
                validate_frame(data, 32, 8, True)
            self.assertEqual(self.native(data), -1)

    def test_existing_vendor_fixtures_remain_valid(self):
        cases = json.loads((ROOT / "tests/fixtures/vendor_fixtures.json").read_text())["cases"]
        for name, row in cases.items():
            with self.subTest(name=name):
                data = bytes.fromhex(row["frame_hex"]) + b"\0"
                count = (row["width"] // 32) * (row["height"] // 8)
                self.assertEqual(len(validate_frame(data, row["width"], row["height"], True)), count)
                self.assertEqual(self.native(data, row["width"], row["height"]), count)


if __name__ == "__main__":
    unittest.main()
