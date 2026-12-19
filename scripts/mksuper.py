#!/usr/bin/env python3
"""
mksuper.py - Generate an Android Dynamic Partition (LP Metadata v10.2) super.img
for OpenHarmony on Qualcomm SM8850 (OnePlus Pad 3 Pro, super=16626221056 bytes).

Matches AOSP system/core/fs_mgr/liblp/include/liblp/metadata_format.h byte-for-byte.
"""
import argparse
import hashlib
import os
import struct
import sys

LP_METADATA_GEOMETRY_MAGIC = 0x616C4467
LP_METADATA_GEOMETRY_SIZE = 4096
LP_PARTITION_RESERVED_BYTES = 4096
LP_METADATA_HEADER_MAGIC = 0x414C5030
LP_METADATA_MAJOR_VERSION = 10
LP_METADATA_MINOR_VERSION = 2  # 10.2 (256-byte header, matches Android 12-17 liblp)
LP_SECTOR_SIZE = 512

LP_PARTITION_ATTR_READONLY = 1 << 0
LP_TARGET_TYPE_LINEAR = 0


def align_up(value: int, alignment: int) -> int:
    return (value + alignment - 1) & ~(alignment - 1)


def build_geometry(metadata_max_size: int, metadata_slot_count: int, logical_block_size: int) -> bytes:
    # struct LpMetadataGeometry (52 bytes padded to 4096):
    # uint32_t magic; uint32_t struct_size; uint8_t checksum[32];
    # uint32_t metadata_max_size; uint32_t metadata_slot_count; uint32_t logical_block_size;
    struct_size = 52
    zero_ck = b"\x00" * 32
    raw = struct.pack(
        "<II32sIII",
        LP_METADATA_GEOMETRY_MAGIC,
        struct_size,
        zero_ck,
        metadata_max_size,
        metadata_slot_count,
        logical_block_size,
    )
    ck = hashlib.sha256(raw).digest()
    packed = struct.pack(
        "<II32sIII",
        LP_METADATA_GEOMETRY_MAGIC,
        struct_size,
        ck,
        metadata_max_size,
        metadata_slot_count,
        logical_block_size,
    )
    return packed.ljust(LP_METADATA_GEOMETRY_SIZE, b"\x00")


def pack_table_descriptor(offset: int, num_entries: int, entry_size: int) -> bytes:
    return struct.pack("<III", offset, num_entries, entry_size)


def build_metadata_slot(
    super_size: int,
    alignment: int,
    group_name: str,
    group_max_size: int,
    partitions: list,
    first_logical_sector: int,
) -> bytes:
    # Tables:
    # 1. LpMetadataPartition (52 bytes each):
    #    char name[36]; uint32_t attributes; uint32_t first_extent_index;
    #    uint32_t num_extents; uint32_t group_index;
    part_entries = bytearray()
    extent_entries = bytearray()
    cur_sector = first_logical_sector

    for idx, (pname, img_path, img_size) in enumerate(partitions):
        sectors = align_up(img_size, LP_SECTOR_SIZE) // LP_SECTOR_SIZE
        # Align start sector to alignment (1 MiB default)
        align_sectors = alignment // LP_SECTOR_SIZE
        cur_sector = align_up(cur_sector, align_sectors)

        name_bytes = pname.encode("ascii")
        if len(name_bytes) > 36:
            raise ValueError(f"Partition name too long (>36): {pname}")
        part_entries += struct.pack(
            "<36sIIII",
            name_bytes.ljust(36, b"\x00"),
            LP_PARTITION_ATTR_READONLY,
            idx,  # first_extent_index
            1,    # num_extents
            1,    # group_index (0 is 'default', 1 is our group)
        )
        # LpMetadataExtent (24 bytes):
        # uint64_t num_sectors; uint32_t target_type; uint64_t target_data; uint32_t target_source;
        extent_entries += struct.pack(
            "<QIQI",
            sectors,
            LP_TARGET_TYPE_LINEAR,
            cur_sector,
            0,  # block_device index 0 ('super')
        )
        partitions[idx] = (pname, img_path, img_size, cur_sector)
        cur_sector += sectors

    # 3. LpMetadataPartitionGroup (48 bytes each):
    #    char name[36]; uint32_t flags; uint64_t maximum_size;
    group_entries = bytearray()
    group_entries += struct.pack("<36sIQ", b"default".ljust(36, b"\x00"), 0, 0)
    group_entries += struct.pack(
        "<36sIQ",
        group_name.encode("ascii").ljust(36, b"\x00"),
        0,
        group_max_size,
    )

    # 4. LpMetadataBlockDevice (64 bytes each):
    #    uint64_t first_logical_sector; uint32_t alignment; uint32_t alignment_offset;
    #    uint64_t size; char partition_name[36]; uint32_t flags;
    bdev_entries = struct.pack(
        "<QIIQ36sI",
        first_logical_sector,
        alignment,
        0,
        super_size,
        b"super".ljust(36, b"\x00"),
        0,
    )

    off_part = 0
    off_ext = off_part + len(part_entries)
    off_grp = off_ext + len(extent_entries)
    off_bdev = off_grp + len(group_entries)
    tables = bytes(part_entries + extent_entries + group_entries + bdev_entries)
    tables_sha = hashlib.sha256(tables).digest()

    # LpMetadataHeader v10.2 (256 bytes: 128-byte v10.0 + 4-byte flags + 124-byte reserved):
    header_size = 256
    descs = (
        pack_table_descriptor(off_part, len(partitions), 52)
        + pack_table_descriptor(off_ext, len(partitions), 24)
        + pack_table_descriptor(off_grp, 2, 48)
        + pack_table_descriptor(off_bdev, 1, 64)
    )
    ext_v1_2 = b"\x00" * 128  # flags=0, reserved=0
    zero_hdr_ck = b"\x00" * 32
    raw_hdr = struct.pack(
        "<IHHI32sI32s48s128s",
        LP_METADATA_HEADER_MAGIC,
        LP_METADATA_MAJOR_VERSION,
        LP_METADATA_MINOR_VERSION,
        header_size,
        zero_hdr_ck,
        len(tables),
        tables_sha,
        descs,
        ext_v1_2,
    )
    assert len(raw_hdr) == header_size
    hdr_ck = hashlib.sha256(raw_hdr).digest()
    hdr = struct.pack(
        "<IHHI32sI32s48s128s",
        LP_METADATA_HEADER_MAGIC,
        LP_METADATA_MAJOR_VERSION,
        LP_METADATA_MINOR_VERSION,
        header_size,
        hdr_ck,
        len(tables),
        tables_sha,
        descs,
        ext_v1_2,
    )
    return hdr + tables


def main():
    ap = argparse.ArgumentParser(description="Build Android LP super.img for OHOS")
    ap.add_argument("--device-size", type=int, default=16626221056, help="Physical super partition size in bytes")
    ap.add_argument("--metadata-size", type=int, default=65536, help="Max metadata size per slot")
    ap.add_argument("--metadata-slots", type=int, default=2, help="Number of metadata slots (2 for A/B)")
    ap.add_argument("--alignment", type=int, default=1048576, help="Partition alignment (default 1MiB)")
    ap.add_argument("--group", default="ohos_dynamic_partitions", help="Partition group name")
    ap.add_argument("--slot-suffix", default="_a", help="Optional suffix appended to partition names (e.g. _a or empty)")
    ap.add_argument("--partition", action="append", required=True, help="name=path/to/image.img")
    ap.add_argument("--output", required=True, help="Output raw super.img path")
    args = ap.parse_args()

    partitions = []
    total_img_bytes = 0
    for spec in args.partition:
        name, path = spec.split("=", 1)
        if not os.path.isfile(path):
            raise FileNotFoundError(f"Image not found: {path}")
        size = os.path.getsize(path)
        full_name = f"{name}{args.slot_suffix}"
        partitions.append((full_name, path, size))
        total_img_bytes += align_up(size, args.alignment)

    # Layout of super partition (matches AOSP liblp):
    # Head:
    #   [0 .. 4095]                        reserved zeros (4 KiB)
    #   [4096 .. 8191]                     primary geometry (4 KiB)
    #   [8192 .. 12287]                    backup geometry (4 KiB)
    #   [12288 .. 12288 + slots*max - 1]   primary metadata slots
    #   [next .. next + slots*max - 1]     backup metadata slots
    # Tail (liblp reserves identical metadata region at end of super for safety):
    meta_region_end = (
        LP_PARTITION_RESERVED_BYTES
        + 2 * LP_METADATA_GEOMETRY_SIZE
        + 2 * args.metadata_slots * args.metadata_size
    )
    first_logical_byte = align_up(meta_region_end, args.alignment)
    first_logical_sector = first_logical_byte // LP_SECTOR_SIZE
    usable_end_byte = args.device_size - align_up(meta_region_end, args.alignment)

    if first_logical_byte + total_img_bytes > usable_end_byte:
        raise ValueError("Logical images exceed usable physical super partition size!")

    geom = build_geometry(args.metadata_size, args.metadata_slots, 4096)
    slot_data = build_metadata_slot(
        super_size=args.device_size,
        alignment=args.alignment,
        group_name=args.group,
        group_max_size=usable_end_byte - first_logical_byte,
        partitions=partitions,
        first_logical_sector=first_logical_sector,
    )
    if len(slot_data) > args.metadata_size:
        raise ValueError(f"Metadata ({len(slot_data)}B) exceeds max ({args.metadata_size}B)")
    slot_padded = slot_data.ljust(args.metadata_size, b"\x00")

    # Compute tight image length (super.img does not need trailing zeros beyond last partition)
    last_end = first_logical_byte
    for pname, img_path, img_size, start_sector in partitions:
        end_byte = start_sector * LP_SECTOR_SIZE + align_up(img_size, LP_SECTOR_SIZE)
        if end_byte > last_end:
            last_end = end_byte
    out_size = align_up(last_end, 4096)

    print(f"Building {args.output}: physical_super={args.device_size} B, image_used={out_size} B ({out_size/1024/1024:.1f} MiB)")
    with open(args.output, "wb") as out:
        out.truncate(out_size)
        # Primary + backup geometry
        out.seek(LP_PARTITION_RESERVED_BYTES)
        out.write(geom)
        out.write(geom)
        # Primary metadata slots (write same table to all slots for single-image bring-up safety)
        for _ in range(args.metadata_slots):
            out.write(slot_padded)
        # Backup metadata slots
        for _ in range(args.metadata_slots):
            out.write(slot_padded)
        # Partition image payloads
        for pname, img_path, img_size, start_sector in partitions:
            offset = start_sector * LP_SECTOR_SIZE
            print(f"  + {pname:<20s} sector={start_sector:<10d} offset=0x{offset:x} size={img_size} B ({img_size/1024/1024:.1f} MiB)")
            out.seek(offset)
            with open(img_path, "rb") as src:
                while True:
                    chunk = src.read(4 * 1024 * 1024)
                    if not chunk:
                        break
                    out.write(chunk)
    print("Done.")


if __name__ == "__main__":
    main()
