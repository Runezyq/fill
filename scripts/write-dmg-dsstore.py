#!/usr/bin/env python3
"""Generate a Finder-compatible Bud1 .DS_Store using Python 3 standard library only."""
import importlib.util
import math
import os
import plistlib
import struct
import sys
import unicodedata
from pathlib import Path

HFS_EPOCH_OFFSET = 2082844800  # seconds between 1904-01-01 and 1970-01-01

ICON_POSITIONS = [
    ("盏 · Fill.app", 175, 176),
    ("Applications", 485, 176),
    ("安装 盏 · Fill.app", 200, 366),
    ("卸载旧版本.app", 330, 366),
    ("使用说明", 460, 366),
]


def _hfs_time(st: os.stat_result) -> int:
    ts = int(getattr(st, "st_birthtime", st.st_mtime))
    return (ts + HFS_EPOCH_OFFSET) & 0xFFFFFFFF


def _tagged_field(tag: int, data: bytes) -> bytes:
    pad = b"\x00" if len(data) % 2 else b""
    return struct.pack(">HH", tag, len(data)) + data + pad


def build_alias_v2(volume_dir: Path, volume_name: str) -> bytes:
    bg_dir = volume_dir / ".background"
    bg_file = bg_dir / "background.tiff"
    if not bg_dir.is_dir() or not bg_file.is_file():
        raise FileNotFoundError("Missing .background/background.tiff inside volume")

    vol_st = os.stat(volume_dir)
    dir_st = os.stat(bg_dir)
    file_st = os.stat(bg_file)

    vol_mac = volume_name.encode("mac_roman", errors="replace")[:27]
    target_name = "background.tiff"
    target_mac = target_name.encode("mac_roman", errors="replace")[:63]

    folder_cnid = dir_st.st_ino & 0xFFFFFFFF
    target_cnid = file_st.st_ino & 0xFFFFFFFF

    extra = bytearray()
    extra += _tagged_field(0x0000, b".background")
    extra += _tagged_field(0x0001, struct.pack(">I", folder_cnid))
    extra += _tagged_field(0x000E, struct.pack(">H", len(target_name)) + target_name.encode("utf-16-be"))
    extra += _tagged_field(0x000F, struct.pack(">H", len(volume_name)) + volume_name.encode("utf-16-be"))
    extra += _tagged_field(0x0012, b"/.background/background.tiff")
    extra += _tagged_field(0x0013, f"/Volumes/{volume_name}".encode("utf-8"))
    extra += struct.pack(">HH", 0xFFFF, 0)

    total_len = 150 + len(extra)
    header = struct.pack(
        ">4sHHHB27sI2sHIB63sII4s4shhIH10s",
        b"\x00\x00\x00\x00",
        total_len,
        2,  # Alias version 2
        0,  # kind: file
        len(vol_mac),
        vol_mac.ljust(27, b"\x00"),
        _hfs_time(vol_st),
        b"H+",
        5,  # disk type: ejectable / disk image
        folder_cnid,
        len(target_mac),
        target_mac.ljust(63, b"\x00"),
        target_cnid,
        _hfs_time(file_st),
        b"\x00\x00\x00\x00",
        b"\x00\x00\x00\x00",
        -1,
        -1,
        0x00000D02,
        0,
        b"\x00" * 10,
    )
    assert len(header) == 150
    return header + bytes(extra)


def _encode_record(name: str, code: bytes, dtype: bytes, value) -> bytes:
    utf16 = name.encode("utf-16-be")
    out = struct.pack(">I", len(utf16) // 2) + utf16 + code + dtype
    if dtype == b"blob":
        out += struct.pack(">I", len(value)) + value
    elif dtype == b"long":
        out += struct.pack(">I", int(value) & 0xFFFFFFFF)
    else:
        raise ValueError(f"Unsupported record data type: {dtype!r}")
    return out


def build_records(volume_dir: Path, volume_name: str) -> list:
    alias_bytes = build_alias_v2(volume_dir, volume_name)

    bwsp = {
        "WindowBounds": "{{220, 160}, {660, 468}}",
        "ContainerShowSidebar": False,
        "ShowToolbar": False,
        "ShowPathbar": False,
        "ShowStatusBar": False,
        "ShowTabView": False,
        "ShowSidebar": False,
    }
    icvp = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,
        "backgroundImageAlias": alias_bytes,
        "iconSize": 96.0,
        "gridSpacing": 100.0,
        "textSize": 12.0,
        "labelOnBottom": True,
        "arrangeBy": "none",
        "showIconPreview": True,
        "showItemInfo": False,
        "backgroundColorRed": 0.976,
        "backgroundColorGreen": 0.976,
        "backgroundColorBlue": 0.978,
    }

    records = [
        (".", b"bwsp", b"blob", plistlib.dumps(bwsp, fmt=plistlib.FMT_BINARY)),
        (".", b"icvp", b"blob", plistlib.dumps(icvp, fmt=plistlib.FMT_BINARY)),
        (".", b"vSrn", b"long", 1),
    ]

    actual_entries = {
        unicodedata.normalize("NFC", entry): entry
        for entry in os.listdir(volume_dir)
    }
    for display_name, x, y in ICON_POSITIONS:
        norm_name = unicodedata.normalize("NFC", display_name)
        if norm_name in actual_entries:
            disk_name = actual_entries[norm_name]
            iloc_blob = struct.pack(">IIII", int(x), int(y), 0xFFFFFFFF, 0)
            records.append((disk_name, b"Iloc", b"blob", iloc_blob))

    records.sort(key=lambda r: (r[0].lower().encode("utf-16-be"), r[1]))
    return records


def build_dsstore_bytes(records: list) -> bytes:
    node_payload = bytearray(struct.pack(">II", 0, len(records)))
    for name, code, dtype, value in records:
        node_payload += _encode_record(name, code, dtype, value)

    page_size = max(0x1000, 1 << max(12, math.ceil(math.log2(max(len(node_payload), 1)))))
    node_log2 = int(math.log2(page_size))
    node_size = page_size
    node_data = bytes(node_payload).ljust(node_size, b"\x00")

    # Buddy-aligned layout inside total heap (relative to byte 4):
    #   [0x0000, 0x0020)  allocator header (32 bytes, log2=5)
    #   [0x0020, 0x0040)  block 1: DSDB superblock (32 bytes, log2=5)
    #   [0x0040..0x0800)  free buddy blocks: 6, 7, 8, 9, 10
    #   [0x0800, 0x1000)  block 0: root allocator block (2048 bytes, log2=11)
    #   [node_addr, node_addr + node_size) block 2: B-tree leaf node (node_log2 >= 12)
    #   free blocks up to heap_size
    dsdb_addr = 0x0020
    dsdb_log2 = 5
    root_addr = 0x0800
    root_log2 = 11
    root_size = 1 << root_log2
    node_addr = node_size  # 0x1000 for node_log2=12, 0x2000 for 13, etc.
    heap_size = node_addr * 2

    def enc_addr(offset: int, log2_size: int) -> int:
        return (offset & ~0x1F) | (log2_size & 0x1F)

    offsets = [
        enc_addr(root_addr, root_log2),
        enc_addr(dsdb_addr, dsdb_log2),
        enc_addr(node_addr, node_log2),
    ]
    offsets_table = offsets + [0] * (256 - len(offsets))

    root = bytearray()
    root += struct.pack(">II", len(offsets), 0)
    root += struct.pack(">256I", *offsets_table)
    root += struct.pack(">I", 1)  # 1 directory entry
    root += struct.pack(">B4sI", 4, b"DSDB", 1)

    free_buckets = {i: [] for i in range(32)}
    # Free buddy blocks between 0x0040 and 0x0800 (free list entries are plain offsets)
    for k in (6, 7, 8, 9, 10):
        free_buckets[k].append(1 << k)
    # Free gap if node_log2 > 12: [0x1000, node_addr)
    gap_offset = 0x1000
    while gap_offset < node_addr:
        k = int(math.log2(gap_offset))
        free_buckets[k].append(gap_offset)
        gap_offset += 1 << k
    # Trailing buddy block matching Finder's allocator layout
    heap_size = node_addr * 4
    free_buckets[node_log2 + 1].append(node_addr * 2)

    for k in range(32):
        entries = free_buckets[k]
        root += struct.pack(">I", len(entries))
        for entry in entries:
            root += struct.pack(">I", entry)

    if len(root) > root_size:
        raise ValueError("Root allocator block exceeded allocated size")
    root_data = bytes(root).ljust(root_size, b"\x00")

    dsdb_data = struct.pack(">5I", 2, 0, len(records), 1, page_size).ljust(32, b"\x00")

    # Assemble file (4-byte alignment prefix + 32-byte header + buddy heap)
    buf = bytearray(4 + heap_size)
    struct.pack_into(">I4sIII16s", buf, 0, 1, b"Bud1", root_addr, root_size, root_addr, b"\x00" * 16)
    buf[4 + dsdb_addr : 4 + dsdb_addr + len(dsdb_data)] = dsdb_data
    buf[4 + root_addr : 4 + root_addr + len(root_data)] = root_data
    buf[4 + node_addr : 4 + node_addr + len(node_data)] = node_data
    return bytes(buf)


def verify_no_private_paths(payload: bytes, roots: list) -> None:
    if not roots:
        return
    verifier_path = Path(__file__).resolve().with_name("verify-release-privacy.py")
    spec = importlib.util.spec_from_file_location("verify_release_privacy", verifier_path)
    if spec is None or spec.loader is None:
        raise RuntimeError("Unable to load verify-release-privacy.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    patterns = module.path_patterns([Path(r) for r in roots])
    if any(pattern in payload for pattern in patterns):
        raise ValueError("Generated .DS_Store contains a builder local path")


def main(argv: list) -> int:
    if len(argv) < 3:
        sys.exit("用法：python3 scripts/write-dmg-dsstore.py <mounted-volume-dir> <volume-name> [privacy-root ...]")
    volume_dir = Path(argv[1])
    volume_name = argv[2]
    privacy_roots = argv[3:]

    records = build_records(volume_dir, volume_name)
    payload = build_dsstore_bytes(records)
    verify_no_private_paths(payload, privacy_roots)

    out_path = volume_dir / ".DS_Store"
    out_path.write_bytes(payload)
    print(f"已写入 Finder 视图布局：{out_path.name}（{len(records)} 条记录，{len(payload)} 字节）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
