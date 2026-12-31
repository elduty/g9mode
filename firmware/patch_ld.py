#!/usr/bin/env python3
"""Local Dimming over DDC/CI for the 49" Samsung Odyssey Neo G9, firmware 1015.0 only.

Builds a firmware image with two changes to the stock M-A9549GGPA-1015.0 image:

  * the DisplayPort DDC/CI patch from zhubaohi/neo-g9-49-dp-ddcci (one byte), and
  * a new body for the SET handler of VCP 0xE7, which makes a write of 0 to 3 set
    Local Dimming to Off, Auto, Low or High through the same call the OSD menu
    makes, and
  * a GET handler for VCP 0xE7 in the words that body left unused, which answers a
    read with the current Local Dimming setting (0 to 3) the way the stock GET of
    VCP 0xDC answers with its own setting, and
  * a shorter blank when Local Dimming goes between Off and on: the stock firmware
    keeps the backlight off for 2000 ms, this image for 300 ms. See firmware/README.md.

It also writes two rollbacks: the same image with the stock 2000 ms blank, and the
DisplayPort-only image (byte-identical to the one the upstream project publishes).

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
DP_LD_SHA256 = "b210493a390b21a0b37948fd80b4ede427132d974e1190ada803cdd97ba72052"
DP_LD_BLANK_SHA256 = "128af4c74de5e9b375d800fd2c9489419bab946b160c00e3311b92961f8aa956"
DP_LD_BLANK_SUM16 = 0x44DB
CHANGED_BYTES = 64  # 1 DP byte + 34 (SET body) + 27 (GET body) + 2 (GET slot)
CHANGED_BYTES_BLANK = CHANGED_BYTES + 2  # the timer's immediate: 0x7d0 -> 0x12c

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
GET_TABLE_VA = 0x00B560   # GET VCP jump table (256 x u32)
GET_DEFAULT_VA = 0x00CA04 # default GET slot: reply "unsupported"
GET_VA = 0x00C184         # new GET handler: the old 0xE7 words after the new SET body
GET_READ_VA = 0x00D14C    # tail of GET 0xDC: call GetOsdValue(%o0) ; ba 0xca20 ; stb %o0,[%fp-0x4f]

# Stock bytes that must be present: the first 11 words of the 0xE7 handler,
# and the words on either side of it.
STOCK_E7_HEAD = bytes.fromhex(
    "c20c6004" "80a06000" "128002f9" "80a0600a" "e20c6005" "80a46001"
    "02800330" "80a46000" "32bfffac" "82102001" "3b2a00ea")
GUARD_BEFORE = bytes.fromhex("10bfffb6" "82102001")   # VA 0xc150: ba 0xc028 ; mov 1,%g1 (no fallthrough)
GUARD_AFTER_VA = 0x00C1C0
GUARD_AFTER = bytes.fromhex("10bfff9a" "82102001" "4002ece6")  # end of 0xE7, head of the 0x1F handler
# The next 7 words of the old 0xE7 handler. Only the old handler reached them (directly,
# and from 0xce5c through its own SL=1 path at 0xce30), so the new SET body leaves them dead.
STOCK_GET_SITE = bytes.fromhex(
    "a01761c2" "ea14202e" "233fffe0" "822d4011" "9530600f" "940aa001" "c234202e")
# The read tail of the stock GET 0xDC handler, which the new GET handler branches into.
GET_READ_HEAD = bytes.fromhex("4002ed23" "01000000" "10bffe33" "d02fbfb1")
# GET table entries that must hold their stock targets.
GET_SLOTS = {0xE7: GET_DEFAULT_VA, 0xDC: 0x00D3B4}
# First word of each function the new body branches to or calls.
CALLEE_HEADS = {
    SETOSDVALUE_VA: bytes.fromhex("9de3bf98"),  # save %sp,-104,%sp
    UNSUPPORTED_VA: bytes.fromhex("82102001"),  # mov 1,%g1
    SET_OK_VA: bytes.fromhex("fa0b60b9"),       # ldub [%o5+0xb9],%i5
}
# SET table entries that must hold their stock targets.
SET_SLOTS = {0xE7: E7_VA, 0x10: 0x00C76C, 0x00: UNSUPPORTED_VA}
# The blank in the Local Dimming resolver (0xd00e4), when Local Dimming goes between
# Off and on: the backlight goes off, a flag is set, timer 0x15 starts with 2000 ms,
# and the resolver switches the backlight on again once that timer has expired
# (0xd0554). The flag and timer 0x15 are used nowhere else. Only the timer's
# length changes.
#  d04a0 7fff44bd call 0xa1794          backlight off
#  d04a4 292a00e2 sethi 0x2a00e2,%l4    (delay)
#  d04a8 a2102001 mov 1,%l1
#  d04ac e22d2343 stb %l1,[%l4+0x343]   blanked flag
#  d04b0 90102015 mov 0x15,%o0          timer 0x15
#  d04b4 7fffae8a call 0xbbedc          start the timer
#  d04b8 921027d0 mov 0x7d0,%o1         (delay) 2000 ms -> 0x12c, 300 ms
BLANK_VA = 0x0D04A0
BLANK_TIMER_VA = 0x0D04B8
TIMER_START_VA = 0x0BBEDC
STOCK_BLANK_SITE = bytes.fromhex(
    "7fff44bd" "292a00e2" "a2102001" "e22d2343" "90102015" "7fffae8a" "921027d0")
BLANK_MS = 300
EXPECTED_BLANK = bytes.fromhex("9210212c")  # mov 0x12c,%o1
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

# The new GET 0xE7 handler: the stock GET 0xDC handler (0xd3b4) with the Local Dimming item.
#  c184 92102003 mov 3,%o1
#  c188 d22fbfaf stb %o1,[%fp-0x51]     maximum, low byte
#  c18c c02fbfab stb %g0,[%fp-0x55]     result: supported
#  c190 c02fbfae stb %g0,[%fp-0x52]     maximum, high byte
#  c194 c02fbfb0 stb %g0,[%fp-0x50]     current, high byte
#  c198 108003ed ba 0xd14c              GetOsdValue(%o0) -> current, low byte; reply
#  c19c 9010205f mov 0x5f,%o0           (delay) OSD item: Local Dimming
EXPECTED_GET = bytes.fromhex(
    "92102003" "d22fbfaf" "c02fbfab" "c02fbfae" "c02fbfb0" "108003ed" "9010205f")

G0, O0, O1, O2, O5, FP, L1 = 0, 8, 9, 10, 13, 30, 17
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


def stb(rd, rs1, off): return f3i(3, rd, 0x05, rs1, off)


def get_handler_words() -> bytes:
    """Encode the new GET 0xE7 handler at GET_VA."""
    words = [movi(3, O1),
             stb(O1, FP, -0x51),                        # maximum 3
             stb(G0, FP, -0x55),                        # supported
             stb(G0, FP, -0x52),
             stb(G0, FP, -0x50)]
    words.append(bicc(BA, GET_VA + 4 * len(words), GET_READ_VA))
    words.append(movi(LD_OSD_ITEM, O0))                 # delay: GetOsdValue(0x5f)
    return b"".join(struct.pack(">I", w) for w in words)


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


def blank_word() -> bytes:
    """mov BLANK_MS,%o1: the timer length the resolver passes for the blank."""
    return struct.pack(">I", movi(BLANK_MS, O1))


def sum16(data: bytes) -> int:
    """Whole-file 16-bit byte sum, which the USB updater checks against the filename."""
    return sum(data) & 0xFFFF


def image_name_for(s16: int) -> str:
    """Filename the updater accepts: version 0000.0 and the sum16 in brackets."""
    return f"M-A9549GGPA-0000.0[{s16:04X}].img"


def image_name(data: bytes) -> str:
    return image_name_for(sum16(data))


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
    need(at(GET_VA, len(STOCK_GET_SITE)) == STOCK_GET_SITE, "words for the GET handler: stock bytes not found")
    need(at(GET_READ_VA, len(GET_READ_HEAD)) == GET_READ_HEAD, "GET 0xDC read tail: stock bytes not found")
    for code, target in GET_SLOTS.items():
        need(word(GET_TABLE_VA + 4 * code) == target, f"GET table slot 0x{code:02X} does not point at 0x{target:X}")
    return c5_start + E7_VA


def apply_dp(img: bytes, dp_off: int = DP_OFF) -> bytes:
    """The upstream DP patch: mov 0x50,%l1 -> mov 0x52,%l1."""
    need(bytes(img[dp_off - 3:dp_off + 1]) == DP_STOCK_WORD, "DP DDC init word not found")
    out = bytearray(img)
    out[dp_off] = DP_NEW_BYTE
    return bytes(out)


def apply_ld(img: bytes, c5_start: int = C5_START) -> bytes:
    """Replace the first 18 words of the 0xE7 handler with the new SET and GET bodies,
    and point GET slot 0xE7 at the GET body; every site is checked first."""
    e7 = check_ld_sites(img, c5_start)
    body = ld_handler_words()
    need(body == EXPECTED_NEW, "encoder disagrees with the hand-checked bytes")
    get = get_handler_words()
    need(get == EXPECTED_GET, "GET encoder disagrees with the hand-checked bytes")
    out = bytearray(img)
    out[e7:e7 + len(body)] = body
    g = c5_start + GET_VA
    out[g:g + len(get)] = get
    slot = c5_start + GET_TABLE_VA + 4 * 0xE7
    out[slot:slot + 4] = struct.pack(">I", GET_VA)
    return bytes(out)


def apply_blank(img: bytes, c5_start: int = C5_START) -> bytes:
    """Shorten the Local Dimming Off<->on blank from 2000 ms to BLANK_MS; the site is checked first."""
    site = c5_start + BLANK_VA
    need(bytes(img[site:site + len(STOCK_BLANK_SITE)]) == STOCK_BLANK_SITE,
         "Local Dimming blank: stock bytes not found")
    word = blank_word()
    need(word == EXPECTED_BLANK, "blank encoder disagrees with the hand-checked word")
    out = bytearray(img)
    t = c5_start + BLANK_TIMER_VA
    out[t:t + 4] = word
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


def build(stock: bytes, repo) -> tuple[bytes, bytes, bytes]:
    """Return (DP+LD+short blank image, DP+LD image, DP-only image) from the verified stock image."""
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

    blank = apply_blank(mod)
    changed = diff_offsets(stock, blank)
    need(len(changed) == CHANGED_BYTES_BLANK, f"expected {CHANGED_BYTES_BLANK} changed bytes, got {len(changed)}")
    need(all(c5["p_start"] <= i < c5["p_end"] for i in changed), "a change falls outside chunk 5")
    need(repo.verify_chunk_checksums(blank, repo.parse_nvtsc_chunks(blank), unpadded) is False,
         "container checksums changed")
    need(hashlib.sha256(blank).hexdigest() == DP_LD_BLANK_SHA256 and sum16(blank) == DP_LD_BLANK_SUM16,
         "DP+LD+short blank image does not match the verified build")
    return blank, mod, dp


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
        blank, mod, dp = build(stock, repo)
    except (PatchError, ValueError, OSError) as e:
        print(f"patch_ld: {e}", file=sys.stderr)
        return 1

    blank_path = os.path.join(args.out, image_name(blank))
    ld_path = os.path.join(args.out, "rollback_ld", image_name(mod))
    dp_path = os.path.join(args.out, "rollback_dp_only", image_name(dp))
    for path, data in ((blank_path, blank), (ld_path, mod), (dp_path, dp)):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)

    for label, path, data in (("DP + Local Dimming + 300 ms blank", blank_path, blank),
                              ("DP + Local Dimming, 2000 ms blank (rollback)", ld_path, mod),
                              ("DP only (rollback)", dp_path, dp)):
        print(f"{label}: {path}\n  sum16 0x{sum16(data):04X}  sha256 {hashlib.sha256(data).hexdigest()}")
    print(f"changed bytes vs stock: {CHANGED_BYTES_BLANK}")
    for i in sorted(diff_offsets(stock, blank)):
        print(f"  file 0x{i:06x}  {stock[i]:02x} -> {blank[i]:02x}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
