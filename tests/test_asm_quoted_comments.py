"""Check quoted data literals through the assembler's actual CLI."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class QuotedCommentTests(unittest.TestCase):
    def assemble_data(self, source):
        with tempfile.TemporaryDirectory() as work:
            source_path = Path(work) / "capture.s"
            output = Path(work) / "capture"
            source_path.write_text(source, encoding="ascii")
            run = subprocess.run(
                [sys.executable, str(ROOT / "tools/asm.py"), str(source_path), "-o", str(output)],
                capture_output=True, text=True, timeout=15,
            )
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            data = output.with_suffix(".dmem.hex").read_text().splitlines()
            return b"".join(int(word, 16).to_bytes(4, "little") for word in data)

    def assert_data(self, source, expected):
        self.assertEqual(self.assemble_data(source), expected + b"\x00" * (-len(expected) % 4))

    def test_hash_and_slashes_inside_literal_are_data(self):
        self.assert_data('.data\nmsg: .asciz "https://host/#port" # trailing comment\n',
                         b"https://host/#port\x00")

    def test_escaped_quote_does_not_end_literal_or_enable_comments(self):
        self.assert_data(r'.ascii "\"#//;"  // outside the string' + '\n', b'"#//;')

    def test_semicolon_after_literal_is_a_comment(self):
        self.assert_data('.asciz "port;ok" ; comment outside\n', b"port;ok\x00")

    def test_numeric_directive_comments_and_terminators_keep_their_meaning(self):
        self.assert_data('.data\n.byte 0x41 ; comment\n.byte 0x42 // comment\n'
                         '.byte 0x43 # comment\n.string "D"\n', b"ABCD\x00")


if __name__ == "__main__":
    unittest.main()
