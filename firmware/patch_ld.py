#!/usr/bin/env python3
"""Local Dimming over DDC/CI for the 49" Samsung Odyssey Neo G9, firmware 1015.0 only.

Builds a firmware image with two changes to the stock M-A9549GGPA-1015.0 image:

  * the DisplayPort DDC/CI patch from zhubaohi/neo-g9-49-dp-ddcci (one byte), and
  * a new body for the write-only SET handler of VCP 0xE7, which makes a write of
    0 to 3 set Local Dimming to Off, Auto, Low or High through the same call the
    OSD menu makes. See firmware/README.md.

It also writes the DisplayPort-only image (byte-identical to the one the upstream
project publishes) as a rollback.

The container parsing and the DP patch site come from the upstream patch_firmware.py
in your own clone of https://github.com/zhubaohi/neo-g9-49-dp-ddcci, loaded by path.
That project is MIT-licensed, copyright (c) 2026 zhubaohi; this builder only
reuses its functions and its DP byte. Standard library only.

Usage:
  python3 -I patch_ld.py --dp-repo PATH/TO/neo-g9-49-dp-ddcci STOCK.zip|STOCK.img [--out DIR]

Use at your own risk: flashing modified firmware can brick the monitor.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import os
import struct
import sys

# Stock M-A9549GGPA-1015.0 image (the .img inside Samsung's zip).
STOCK_SHA256 = "afbfdde1a39b894ec2f0807a204518e474a67aa4e8a3be326dd6416d066787e1"
STOCK_SIZE = 7_878_784
STOCK_SUM16 = 0x4063
# Outputs; the builder refuses to write anything that does not hash to these.
DP_ONLY_SHA256 = "70b3e49b45a9c6f9cf300834d4abe50454a7baefaf653f1bb206266f7dd4cd53"
DP_LD_SHA256 = "bddfa09fae2e09f7c47c6593ab4cfb7743ce9c547daa8e7d4414822563b3f69d"
CHANGED_BYTES = 35  # 1 DP byte + 34 bytes of the 0xE7 handler

# Leon2M (SPARC V8, big-endian) addresses are virtual addresses inside chunk 5;
# file offset = chunk 5 payload start + VA.
C5_START = 0x02AF60
DP_VA, DP_OFF = 0x0A152C, 0x0CC48F
E7_VA = 0x00C158          # SET jump-table target for VCP 0xE7
SET_TABLE_VA = 0x00B174   # SET VCP jump table (256 x u32)
SETOSDVALUE_VA = 0x0C8E48 # SetOsdValue(id, value, flag)
UNSUPPORTED_VA = 0x00C024 # default SET slot: mov 1,%g1 ; ba 0xbef8
SET_OK_VA = 0x00C0A4      # SET success tail: [0x2a00df+0xb9] |= 1 ; ba 0xc028
LD_OSD_ITEM = 0x5F        # OSD item id of Local Dimming

# Stock bytes that must be present: the first 11 words of the 0xE7 handler,
# and the words on either side of it.
STOCK_E7_HEAD = bytes.fromhex(
    "c20c6004" "80a06000" "128002f9" "80a0600a" "e20c6005" "80a46001"
    "02800330" "80a46000" "32bfffac" "82102001" "3b2a00ea")
GUARD_BEFORE = bytes.fromhex("10bfffb6" "82102001")   # VA 0xc150: ba 0xc028 ; mov 1,%g1 (no fallthrough)
GUARD_AFTER_VA = 0x00C1C0
GUARD_AFTER = bytes.fromhex("10bfff9a" "82102001" "4002ece6")  # end of 0xE7, head of the 0x1F handler
# First word of each function the new body branches to or calls.
CALLEE_HEADS = {
    SETOSDVALUE_VA: bytes.fromhex("9de3bf98"),  # save %sp,-104,%sp
    UNSUPPORTED_VA: bytes.fromhex("82102001"),  # mov 1,%g1
    SET_OK_VA: bytes.fromhex("fa0b60b9"),       # ldub [%o5+0xb9],%i5
}
# SET table entries that must hold their stock targets.
SET_SLOTS = {0xE7: E7_VA, 0x10: 0x00C76C, 0x00: UNSUPPORTED_VA}
DP_STOCK_WORD = bytes.fromhex("a2102050")  # mov 0x50,%l1
DP_NEW_BYTE = 0x52                         # mov 0x52,%l1: DP1 joins HDMI1 + HDMI2

# The new 0xE7 body, encoded by hand and checked against the encoder below.
#  c158 d00c6004 ldub [%l1+4],%o0      SH
#  c15c 80a22000 cmp %o0,0
#  c160 12bfffb1 bne 0xc024            SH != 0: ignored like an unsupported VCP
#  c164 d20c6005 ldub [%l1+5],%o1      (delay) SL
#  c168 80a26003 cmp %o1,3
#  c16c 18bfffae bgu 0xc024            SL > 3: ignored
#  c170 9010205f mov 0x5f,%o0          (delay)
#  c174 4002f335 call 0xc8e48          SetOsdValue(0x5f, SL, 1)
#  c178 94102001 mov 1,%o2             (delay) flag 1, as the OSD menu
#  c17c 10bfffca ba 0xc0a4             SET success tail
#  c180 1b2a00df sethi 0x2a00df,%o5    (delay) base the tail expects
EXPECTED_NEW = bytes.fromhex(
    "d00c6004" "80a22000" "12bfffb1" "d20c6005" "80a26003" "18bfffae"
    "9010205f" "4002f335" "94102001" "10bfffca" "1b2a00df")

G0, O0, O1, O2, O5, L1 = 0, 8, 9, 10, 13, 17
BA, BNE, BGU = 8, 9, 0xC


class PatchError(Exception):
    """The input is not what this builder was verified against."""


def need(cond: bool, msg: str) -> None:
    if not cond:
        raise PatchError(msg)


def f3i(op: int, rd: int, op3: int, rs1: int, simm: int) -> int:
    return (op << 30) | (rd << 25) | (op3 << 19) | (rs1 << 14) | (1 << 13) | (simm & 0x1FFF)


def ldub(rs1, off, rd): return f3i(3, rd, 0x01, rs1, off)
def cmpi(rs1, imm): return f3i(2, G0, 0x14, rs1, imm)   # subcc rs1, imm, %g0
def movi(imm, rd): return f3i(2, rd, 0x02, G0, imm)     # or %g0, imm, rd
def sethi(imm22, rd): return (rd << 25) | (4 << 22) | (imm22 & 0x3FFFFF)


def bicc(cond: int, pc: int, target: int) -> int:
    d = (target - pc) // 4
    need(-(1 << 21) <= d < (1 << 21) and (target - pc) % 4 == 0, "branch out of range")
    return (cond << 25) | (2 << 22) | (d & 0x3FFFFF)


def call(pc: int, target: int) -> int:
    return (1 << 30) | (((target - pc) // 4) & 0x3FFFFFFF)


def ld_handler_words() -> bytes:
    """Encode the new 0xE7 body at E7_VA."""
    words = []

    def pc() -> int:
        return E7_VA + 4 * len(words)

    words.append(ldub(L1, 4, O0))                   # %o0 = SH
    words.append(cmpi(O0, 0))
    words.append(bicc(BNE, pc(), UNSUPPORTED_VA))   # SH != 0 -> ignore
    words.append(ldub(L1, 5, O1))                   # delay: %o1 = SL
    words.append(cmpi(O1, 3))
    words.append(bicc(BGU, pc(), UNSUPPORTED_VA))   # SL > 3 (unsigned) -> ignore
    words.append(movi(LD_OSD_ITEM, O0))             # delay: %o0 = 0x5f
    words.append(call(pc(), SETOSDVALUE_VA))        # SetOsdValue(0x5f, SL, 1)
    words.append(movi(1, O2))                       # delay: flag = 1
    words.append(bicc(BA, pc(), SET_OK_VA))         # success tail
    words.append(sethi(0x2A00DF, O5))               # delay: %o5 = 0xA8037C00
    return b"".join(struct.pack(">I", w) for w in words)


def sum16(data: bytes) -> int:
    """Whole-file 16-bit byte sum, which the USB updater checks against the filename."""
    return sum(data) & 0xFFFF


def image_name(data: bytes) -> str:
    """Filename the updater accepts: version 0000.0 and the sum16 in brackets."""
    return f"M-A9549GGPA-0000.0[{sum16(data):04X}].img"


def check_ld_sites(img: bytes, c5_start: int = C5_START) -> int:
    """Assert the stock bytes at every site the LD patch reads or writes; return the 0xE7 file offset."""
    def at(va: int, n: int) -> bytes:
        return bytes(img[c5_start + va:c5_start + va + n])

    def word(va: int) -> int:
        return struct.unpack(">I", at(va, 4))[0]

    need(at(E7_VA, len(STOCK_E7_HEAD)) == STOCK_E7_HEAD, "0xE7 handler: stock bytes not found")
    need(at(E7_VA - len(GUARD_BEFORE), len(GUARD_BEFORE)) == GUARD_BEFORE,
         "word before the 0xE7 handler is not the expected unconditional branch")
    need(at(GUARD_AFTER_VA, len(GUARD_AFTER)) == GUARD_AFTER, "0xE7 handler tail / 0x1F handler head mismatch")
    for code, target in SET_SLOTS.items():
        need(word(SET_TABLE_VA + 4 * code) == target, f"SET table slot 0x{code:02X} does not point at 0x{target:X}")
    for va, head in CALLEE_HEADS.items():
        need(at(va, len(head)) == head, f"unexpected code at 0x{va:X}")
    return c5_start + E7_VA


def apply_dp(img: bytes, dp_off: int = DP_OFF) -> bytes:
    """The upstream DP patch: mov 0x50,%l1 -> mov 0x52,%l1."""
    need(bytes(img[dp_off - 3:dp_off + 1]) == DP_STOCK_WORD, "DP DDC init word not found")
    out = bytearray(img)
    out[dp_off] = DP_NEW_BYTE
    return bytes(out)


def apply_ld(img: bytes, c5_start: int = C5_START) -> bytes:
    """Replace the first 11 words of the 0xE7 handler; every site is checked first."""
    e7 = check_ld_sites(img, c5_start)
    body = ld_handler_words()
    need(body == EXPECTED_NEW, "encoder disagrees with the hand-checked bytes")
    out = bytearray(img)
    out[e7:e7 + len(body)] = body
    return bytes(out)


def diff_offsets(a: bytes, b: bytes) -> set[int]:
    return {i for i, (x, y) in enumerate(zip(a, b)) if x != y}


def load_dp_repo(path: str):
    """Load patch_firmware.py from the user's clone of zhubaohi/neo-g9-49-dp-ddcci."""
    script = os.path.join(path, "patch_firmware.py")
    need(os.path.isfile(script), f"{script} not found: --dp-repo must be a clone of zhubaohi/neo-g9-49-dp-ddcci")
    spec = importlib.util.spec_from_file_location("upstream_patch_firmware", script)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    for name in ("load_input_image", "parse_nvtsc_chunks", "get_leon2m_unpadded_size",
                 "locate_and_validate_ddc_site", "verify_chunk_checksums"):
        need(callable(getattr(mod, name, None)), f"{script} has no {name}(): unsupported upstream version")
    return mod


def build(stock: bytes, repo) -> tuple[bytes, bytes]:
    """Return (DP+LD image, DP-only image) from the verified stock image."""
    need(hashlib.sha256(stock).hexdigest() == STOCK_SHA256,
         "not the stock M-A9549GGPA-1015.0 image (SHA-256 mismatch); this patch is for 1015.0 only")
    need(len(stock) == STOCK_SIZE and sum16(stock) == STOCK_SUM16, "stock size or sum16 mismatch")

    chunks = repo.parse_nvtsc_chunks(stock)
    unpadded = repo.get_leon2m_unpadded_size(stock, chunks)
    need(repo.locate_and_validate_ddc_site(stock, chunks) == (DP_VA, DP_OFF), "upstream found the DP site elsewhere")
    need(repo.verify_chunk_checksums(stock, chunks, unpadded) is False, "expected sentinel checksums on chunks 5..8")
    need(all(chunks[i]["csum"] == 0xFFFFFFFF for i in range(5, 9)), "expected sentinel checksums on chunks 5..8")
    c5 = chunks[5]
    need(c5["p_start"] == C5_START, "chunk 5 is not where 1015.0 has it")
    need(E7_VA < c5["size"] and E7_VA < unpadded and GUARD_AFTER_VA < unpadded, "0xE7 handler outside chunk 5")

    dp = apply_dp(stock)
    need(hashlib.sha256(dp).hexdigest() == DP_ONLY_SHA256, "DP-only image does not match the upstream release")
    mod = apply_ld(dp)

    mod_chunks = repo.parse_nvtsc_chunks(mod)
    need([(c["hdr_off"], c["size"], c["csum"]) for c in mod_chunks]
         == [(c["hdr_off"], c["size"], c["csum"]) for c in chunks], "container headers changed")
    need(repo.verify_chunk_checksums(mod, mod_chunks, unpadded) is False, "container checksums changed")
    changed = diff_offsets(stock, mod)
    need(len(changed) == CHANGED_BYTES, f"expected {CHANGED_BYTES} changed bytes, got {len(changed)}")
    need(all(c5["p_start"] <= i < c5["p_end"] for i in changed), "a change falls outside chunk 5")
    need(hashlib.sha256(mod).hexdigest() == DP_LD_SHA256, "DP+LD image does not match the verified build")
    return mod, dp


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Build the DP DDC + Local Dimming (VCP 0xE7) image for the 49\" Neo G9, firmware 1015.0 only.")
    parser.add_argument("--dp-repo", required=True, metavar="PATH",
                        help="your clone of https://github.com/zhubaohi/neo-g9-49-dp-ddcci")
    parser.add_argument("stock", help="Samsung's M-A9549GGPA 1015.0 .zip, or the .img inside it")
    parser.add_argument("--out", default="build", help="output directory (default: build)")
    args = parser.parse_args(argv)

    try:
        repo = load_dp_repo(args.dp_repo)
        stock = repo.load_input_image(args.stock)
        mod, dp = build(stock, repo)
    except (PatchError, ValueError, OSError) as e:
        print(f"patch_ld: {e}", file=sys.stderr)
        return 1

    rollback = os.path.join(args.out, "rollback_dp_only")
    os.makedirs(rollback, exist_ok=True)
    ld_path = os.path.join(args.out, image_name(mod))
    dp_path = os.path.join(rollback, image_name(dp))
    for path, data in ((ld_path, mod), (dp_path, dp)):
        with open(path, "wb") as f:
            f.write(data)

    print(f"DP + Local Dimming : {ld_path}\n  sum16 0x{sum16(mod):04X}  sha256 {hashlib.sha256(mod).hexdigest()}")
    print(f"DP only (rollback) : {dp_path}\n  sum16 0x{sum16(dp):04X}  sha256 {hashlib.sha256(dp).hexdigest()}")
    print(f"changed bytes vs stock: {CHANGED_BYTES}")
    for i in sorted(diff_offsets(stock, mod)):
        print(f"  file 0x{i:06x}  {stock[i]:02x} -> {mod[i]:02x}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
