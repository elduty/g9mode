#!/usr/bin/env python3
"""Tests for firmware/patch_ld.py.

The unit tests need no Samsung firmware: they build a synthetic buffer holding
the stock bytes at every site the patch checks, and check that the patch lands
there, changes nothing else, and refuses a buffer where any one site differs.

The integration test runs only when G9_STOCK_IMG points at Samsung's 1015.0
zip or .img and G9_DP_REPO at a clone of zhubaohi/neo-g9-49-dp-ddcci. It builds
both images and checks their names and SHA-256.

Usage: python3 -B tests/patch_ld.test.py
"""
import contextlib
import hashlib
import importlib.util
import io
import os
import struct
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location("patch_ld", os.path.join(HERE, "..", "firmware", "patch_ld.py"))
P = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(P)


def synthetic() -> bytearray:
    """A buffer with the stock bytes at every checked site and zeros elsewhere."""
    buf = bytearray(P.C5_START + 0xD1000)

    def put(va: int, data: bytes) -> None:
        buf[P.C5_START + va:P.C5_START + va + len(data)] = data

    put(P.E7_VA, P.STOCK_E7_HEAD)
    put(P.GET_VA, P.STOCK_GET_SITE)
    put(P.GET_READ_VA, P.GET_READ_HEAD)
    for code, target in P.GET_SLOTS.items():
        put(P.GET_TABLE_VA + 4 * code, struct.pack(">I", target))
    put(P.E7_VA - len(P.GUARD_BEFORE), P.GUARD_BEFORE)
    put(P.GUARD_AFTER_VA, P.GUARD_AFTER)
    for code, target in P.SET_SLOTS.items():
        put(P.SET_TABLE_VA + 4 * code, struct.pack(">I", target))
    for va, head in P.CALLEE_HEADS.items():
        put(va, head)
    put(P.BLANK_VA, P.STOCK_BLANK_SITE)
    buf[P.DP_OFF - 3:P.DP_OFF + 1] = P.DP_STOCK_WORD
    return buf


def site_offsets() -> list[tuple[str, int]]:
    """One file offset inside every checked site."""
    s = P.C5_START
    sites = [("0xE7 head, first byte", s + P.E7_VA),
             ("0xE7 head, last byte", s + P.E7_VA + len(P.STOCK_E7_HEAD) - 1),
             ("guard before", s + P.E7_VA - len(P.GUARD_BEFORE)),
             ("guard after", s + P.GUARD_AFTER_VA + len(P.GUARD_AFTER) - 1)]
    sites += [(f"SET slot 0x{c:02X}", s + P.SET_TABLE_VA + 4 * c + 3) for c in P.SET_SLOTS]
    sites += [(f"callee 0x{va:X}", s + va) for va in P.CALLEE_HEADS]
    sites += [("dead words for GET, first byte", s + P.GET_VA),
              ("dead words for GET, last byte", s + P.GET_VA + len(P.STOCK_GET_SITE) - 1),
              ("GET read tail, first byte", s + P.GET_READ_VA),
              ("GET read tail, last byte", s + P.GET_READ_VA + len(P.GET_READ_HEAD) - 1)]
    sites += [(f"GET slot 0x{c:02X}", s + P.GET_TABLE_VA + 4 * c + 3) for c in P.GET_SLOTS]
    return sites


class Encoding(unittest.TestCase):
    def test_encoder_matches_hand_checked_bytes(self):
        self.assertEqual(P.ld_handler_words(), P.EXPECTED_NEW)

    def test_body_is_eleven_words(self):
        self.assertEqual(len(P.EXPECTED_NEW), 44)
        self.assertEqual(len(P.STOCK_E7_HEAD), 44)

    def test_branch_targets(self):
        # bne at 0xc160 and bgu at 0xc16c go to the unsupported path, ba at 0xc17c to the success tail.
        def target(i):
            w = struct.unpack(">I", P.EXPECTED_NEW[4 * i:4 * i + 4])[0]
            disp = w & 0x3FFFFF
            if disp & 0x200000:
                disp -= 1 << 22
            return P.E7_VA + 4 * i + 4 * disp
        self.assertEqual(target(2), P.UNSUPPORTED_VA)
        self.assertEqual(target(5), P.UNSUPPORTED_VA)
        self.assertEqual(target(9), P.SET_OK_VA)

    def test_call_target(self):
        w = struct.unpack(">I", P.EXPECTED_NEW[28:32])[0]
        self.assertEqual(w >> 30, 1)
        self.assertEqual(P.E7_VA + 28 + 4 * (w & 0x3FFFFFFF), P.SETOSDVALUE_VA)


class GetEncoding(unittest.TestCase):
    def word(self, i):
        return struct.unpack(">I", P.EXPECTED_GET[4 * i:4 * i + 4])[0]

    def test_encoder_matches_hand_checked_bytes(self):
        self.assertEqual(P.get_handler_words(), P.EXPECTED_GET)

    def test_fits_the_dead_words_it_replaces(self):
        self.assertEqual(len(P.EXPECTED_GET), 28)
        self.assertEqual(len(P.STOCK_GET_SITE), 28)
        # The dead words start right after the new SET body and end before the old 0xE7 tail.
        self.assertEqual(P.GET_VA, P.E7_VA + len(P.EXPECTED_NEW))
        self.assertLessEqual(P.GET_VA + 28, 0xC1B0)

    def test_branches_to_the_read_tail_of_get_0xdc(self):
        w = self.word(5)
        disp = w & 0x3FFFFF
        if disp & 0x200000:
            disp -= 1 << 22
        self.assertEqual(w >> 22 & 0x3FF, 0b0001000010)  # ba (cond 8, op2 2), no annul
        self.assertEqual(P.GET_VA + 20 + 4 * disp, P.GET_READ_VA)

    def test_reads_the_local_dimming_item_with_max_3(self):
        self.assertEqual(self.word(0), 0x92102003)  # mov 3,%o1: maximum
        self.assertEqual(self.word(6), 0x9010205F)  # (delay) mov 0x5f,%o0: GetOsdValue(0x5f)


class BlankEncoding(unittest.TestCase):
    def test_encoder_matches_hand_checked_word(self):
        self.assertEqual(P.blank_word(), P.EXPECTED_BLANK)
        self.assertEqual(P.EXPECTED_BLANK, bytes.fromhex("9210212c"))

    def test_the_timer_is_300_ms_in_the_same_register(self):
        w = struct.unpack(">I", P.EXPECTED_BLANK)[0]
        stock = struct.unpack(">I", P.STOCK_BLANK_SITE[-4:])[0]
        self.assertEqual(w & 0x1FFF, 300)
        self.assertEqual(stock & 0x1FFF, 2000)
        self.assertEqual(w & ~0x1FFF, stock & ~0x1FFF)  # mov simm13, %o1: only the immediate differs

    def test_the_site_is_the_delay_slot_of_the_timer_call(self):
        # 0xd04a0 call backlight off, ..., 0xd04b0 mov 0x15,%o0, 0xd04b4 call 0xbbedc, 0xd04b8 the delay slot.
        self.assertEqual(P.BLANK_VA + len(P.STOCK_BLANK_SITE) - 4, P.BLANK_TIMER_VA)
        call = struct.unpack(">I", P.STOCK_BLANK_SITE[-8:-4])[0]
        self.assertEqual(call >> 30, 1)
        self.assertEqual((P.BLANK_TIMER_VA - 4 + 4 * (call & 0x3FFFFFFF)) & 0xFFFFFFFF, P.TIMER_START_VA)


class Sites(unittest.TestCase):
    def test_ld_patch_lands_on_the_handler_and_nowhere_else(self):
        stock = bytes(synthetic())
        mod = P.apply_ld(stock)
        e7 = P.C5_START + P.E7_VA
        get = P.C5_START + P.GET_VA
        slot = P.C5_START + P.GET_TABLE_VA + 4 * 0xE7
        self.assertEqual(mod[e7:e7 + 44], P.EXPECTED_NEW)
        self.assertEqual(mod[get:get + 28], P.EXPECTED_GET)
        self.assertEqual(struct.unpack(">I", mod[slot:slot + 4])[0], P.GET_VA)
        changed = P.diff_offsets(stock, mod)
        self.assertEqual(len(changed), P.CHANGED_BYTES - 1)
        self.assertTrue(all(e7 <= i < get + 28 or slot <= i < slot + 4 for i in changed))

    def test_other_get_slots_are_left_alone(self):
        stock = bytes(synthetic())
        mod = P.apply_ld(stock)
        dc = P.C5_START + P.GET_TABLE_VA + 4 * 0xDC
        self.assertEqual(mod[dc:dc + 4], stock[dc:dc + 4])

    def test_dp_patch_changes_one_byte(self):
        stock = bytes(synthetic())
        dp = P.apply_dp(stock)
        self.assertEqual(P.diff_offsets(stock, dp), {P.DP_OFF})
        self.assertEqual(dp[P.DP_OFF], 0x52)

    def test_both_patches_change_64_bytes(self):
        self.assertEqual(P.CHANGED_BYTES, 64)
        stock = bytes(synthetic())
        self.assertEqual(len(P.diff_offsets(stock, P.apply_ld(P.apply_dp(stock)))), P.CHANGED_BYTES)

    def test_short_blank_changes_two_bytes_of_the_timer_word(self):
        stock = bytes(synthetic())
        mod = P.apply_blank(stock)
        t = P.C5_START + P.BLANK_TIMER_VA
        self.assertEqual(mod[t:t + 4], P.EXPECTED_BLANK)
        self.assertEqual(P.diff_offsets(stock, mod), {t + 2, t + 3})

    def test_all_three_patches_change_66_bytes(self):
        self.assertEqual(P.CHANGED_BYTES_BLANK, 66)
        stock = bytes(synthetic())
        mod = P.apply_blank(P.apply_ld(P.apply_dp(stock)))
        self.assertEqual(len(P.diff_offsets(stock, mod)), P.CHANGED_BYTES_BLANK)

    def test_blank_site_is_checked(self):
        s = P.C5_START + P.BLANK_VA
        for i in range(0, len(P.STOCK_BLANK_SITE), 4):
            with self.subTest(word=hex(P.BLANK_VA + i)):
                buf = synthetic()
                buf[s + i + 3] ^= 0x01
                with self.assertRaises(P.PatchError):
                    P.apply_blank(bytes(buf))

    def test_every_ld_site_is_checked(self):
        for name, off in site_offsets():
            with self.subTest(site=name):
                buf = synthetic()
                buf[off] ^= 0x01
                with self.assertRaises(P.PatchError):
                    P.apply_ld(bytes(buf))

    def test_dp_site_is_checked(self):
        buf = synthetic()
        buf[P.DP_OFF - 1] ^= 0x01
        with self.assertRaises(P.PatchError):
            P.apply_dp(bytes(buf))

    def test_already_patched_is_refused(self):
        with self.assertRaises(P.PatchError):
            P.apply_ld(P.apply_ld(bytes(synthetic())))
        with self.assertRaises(P.PatchError):
            P.apply_dp(P.apply_dp(bytes(synthetic())))
        with self.assertRaises(P.PatchError):
            P.apply_blank(P.apply_blank(bytes(synthetic())))


class Names(unittest.TestCase):
    def test_sum16_wraps(self):
        self.assertEqual(P.sum16(b"\xff" * 257), 0xFFFF)
        self.assertEqual(P.sum16(b"\xff" * 258), 0x00FE)
        self.assertEqual(P.sum16(b""), 0)

    def test_image_name_is_uppercase_and_padded(self):
        self.assertEqual(P.image_name(b"\x0a"), "M-A9549GGPA-0000.0[000A].img")
        self.assertEqual(P.image_name(b"\xff" * 257), "M-A9549GGPA-0000.0[FFFF].img")
        self.assertEqual(P.image_name(b"\xff" * 258), "M-A9549GGPA-0000.0[00FE].img")

    def test_patches_move_sum16_by_their_byte_deltas(self):
        stock = bytes(synthetic())
        delta = (sum(P.EXPECTED_NEW) - sum(P.STOCK_E7_HEAD) + sum(P.EXPECTED_GET) - sum(P.STOCK_GET_SITE)
                 + sum(struct.pack(">I", P.GET_VA)) - sum(struct.pack(">I", P.GET_DEFAULT_VA)) + 2)
        self.assertEqual(P.sum16(P.apply_ld(P.apply_dp(stock))), (P.sum16(stock) + delta) & 0xFFFF)


class Inputs(unittest.TestCase):
    def test_wrong_image_is_refused_before_upstream_is_used(self):
        with self.assertRaisesRegex(P.PatchError, "1015.0"):
            P.build(b"not firmware", None)

    def test_dp_repo_without_the_script(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaisesRegex(P.PatchError, "patch_firmware.py"):
            P.load_dp_repo(d)

    def test_dp_repo_missing_a_function(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "patch_firmware.py"), "w") as f:
                f.write("def load_input_image(p): pass\n")
            with self.assertRaisesRegex(P.PatchError, "parse_nvtsc_chunks"):
                P.load_dp_repo(d)

    def test_dp_repo_is_required(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as cm:
            P.main(["stock.img"])
        self.assertEqual(cm.exception.code, 2)


@unittest.skipUnless(os.environ.get("G9_STOCK_IMG") and os.environ.get("G9_DP_REPO"),
                     "set G9_STOCK_IMG and G9_DP_REPO to build from the real image")
class RealImage(unittest.TestCase):
    def test_build_matches_the_verified_images(self):
        with tempfile.TemporaryDirectory() as out:
            with contextlib.redirect_stdout(io.StringIO()):
                rc = P.main(["--dp-repo", os.environ["G9_DP_REPO"], os.environ["G9_STOCK_IMG"], "--out", out])
            self.assertEqual(rc, 0)
            blank = os.path.join(out, P.image_name_for(P.DP_LD_BLANK_SUM16))
            ld = os.path.join(out, "rollback_ld", "M-A9549GGPA-0000.0[4585].img")
            dp = os.path.join(out, "rollback_dp_only", "M-A9549GGPA-0000.0[4065].img")
            for path, want in ((blank, P.DP_LD_BLANK_SHA256),
                               (ld, "b210493a390b21a0b37948fd80b4ede427132d974e1190ada803cdd97ba72052"),
                               (dp, "70b3e49b45a9c6f9cf300834d4abe50454a7baefaf653f1bb206266f7dd4cd53")):
                with open(path, "rb") as f:
                    self.assertEqual(hashlib.sha256(f.read()).hexdigest(), want)


if __name__ == "__main__":
    sys.exit(not unittest.main(exit=False, verbosity=1).result.wasSuccessful())
