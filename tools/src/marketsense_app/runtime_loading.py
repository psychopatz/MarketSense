"""Read the files emitted into MarketSense's runtime item cache."""

from __future__ import annotations

import re
import struct
import zlib
from pathlib import Path
from typing import Any

from .runtime_values import _header_value, _integer, _number, _tags

RUNTIME_INDEX_NAME = "MS_ItemsIndex.txt"
PZS1_MAGIC = 0x505A5331
PZS1_FORMAT_VERSION = 2
PZS1_HEADER_FMT = ">IHHHHqII"
PZS1_HEADER_SIZE = struct.calcsize(PZS1_HEADER_FMT)
PZS1_SECTION_FMT = ">HHII"
PZS1_SECTION_SIZE = struct.calcsize(PZS1_SECTION_FMT)


def _decode_modified_utf8_bytes(encoded: bytes) -> tuple[bytes, bytes]:
    """Decode Java DataOutputStream.writeUTF Modified UTF-8 payload chunks.

    Returns `(payload_bytes, crc_input_bytes)`. Older Kahlua2 shards emitted
    U+FFFD (`0xEF 0xBF 0xBD`) in place of raw `0xFE` (`254`) for strings > 252
    bytes; `PsychopatzBinaryHash.crc32UpdateBytes` hashes codepoints > 255 as
    little-endian low byte then high byte (`0xFD, 0xFF`). Mapping `0xFFFD` ->
    `0xFE` in `payload_bytes` while preserving `b"\\xfd\\xff"` in `crc_input_bytes`
    validates exact CRC32 integrity on both clean and legacy shards.
    """
    out = bytearray()
    crc_buf = bytearray()
    i = 0
    n = len(encoded)
    while i < n:
        b1 = encoded[i]
        if 0x01 <= b1 <= 0x7F:
            out.append(b1)
            crc_buf.append(b1)
            i += 1
        elif 0xC0 <= b1 <= 0xDF:
            if i + 1 >= n:
                raise ValueError("truncated_modified_utf8")
            b2 = encoded[i + 1]
            if (b2 & 0xC0) != 0x80:
                raise ValueError("invalid_modified_utf8_continuation")
            val = ((b1 & 0x1F) << 6) | (b2 & 0x3F)
            if val > 0xFF:
                raise ValueError(f"modified_utf8_out_of_byte_range:{val}")
            out.append(val)
            crc_buf.append(val)
            i += 2
        elif 0xE0 <= b1 <= 0xEF:
            if i + 2 >= n:
                raise ValueError("truncated_modified_utf8_3byte")
            b2 = encoded[i + 1]
            b3 = encoded[i + 2]
            if (b2 & 0xC0) != 0x80 or (b3 & 0xC0) != 0x80:
                raise ValueError("invalid_modified_utf8_3byte_continuation")
            val = ((b1 & 0x0F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F)
            if val == 0xFFFD:
                out.append(0xFE)
                crc_buf.append(0xFD)
                crc_buf.append(0xFF)
            elif val <= 0xFF:
                out.append(val)
                crc_buf.append(val)
            else:
                raise ValueError(f"modified_utf8_out_of_byte_range:{val}")
            i += 3
        else:
            raise ValueError(f"invalid_modified_utf8_lead:0x{b1:02x}")
    return bytes(out), bytes(crc_buf)


def _decode_bulk_payload(raw: bytes, offset: int, *, return_crc_bytes: bool = False) -> Any:
    if offset + 2 > len(raw):
        raise ValueError("truncated_chunk_count")
    (chunk_count,) = struct.unpack_from(">H", raw, offset)
    pos = offset + 2
    chunks: list[bytes] = []
    crc_chunks: list[bytes] = []
    for _ in range(chunk_count):
        if pos + 2 > len(raw):
            raise ValueError("truncated_chunk_length")
        (utf_len,) = struct.unpack_from(">H", raw, pos)
        pos += 2
        if pos + utf_len > len(raw):
            raise ValueError("truncated_chunk_body")
        decoded_chunk, crc_chunk = _decode_modified_utf8_bytes(raw[pos : pos + utf_len])
        chunks.append(decoded_chunk)
        crc_chunks.append(crc_chunk)
        pos += utf_len
    payload = b"".join(chunks)
    if return_crc_bytes:
        return payload, b"".join(crc_chunks)
    return payload


class _Pzs1Cursor:
    def __init__(self, data: bytes, offset: int = 0) -> None:
        self.data = data
        self.pos = offset
        self.end = len(data)
        self.strings: list[str] = []

    def _take(self, n: int) -> bytes:
        if self.pos + n > self.end:
            raise ValueError("unexpected_eof")
        chunk = self.data[self.pos : self.pos + n]
        self.pos += n
        return chunk

    def read_bool(self) -> bool:
        return self._take(1)[0] != 0

    def read_u8(self) -> int:
        return self._take(1)[0]

    def read_u16(self) -> int:
        return struct.unpack(">H", self._take(2))[0]

    def read_u32(self) -> int:
        return struct.unpack(">I", self._take(4))[0]

    def read_f32(self) -> float:
        return struct.unpack(">f", self._take(4))[0]

    def read_string(self) -> str | None:
        tag = self.read_u8()
        if tag == 0:
            return None
        if tag == 1:
            return ""
        if tag <= 253:
            length = tag - 1
        elif tag == 254:
            length = self.read_u16()
        else:
            length = self.read_u32()
        return self._take(length).decode("utf-8", errors="replace")

    def read_interned(self) -> str | None:
        idx = self.read_u16()
        if idx == 0:
            return None
        if 1 <= idx <= len(self.strings):
            return self.strings[idx - 1]
        raise ValueError(f"invalid_interned_index:{idx}")


def _decode_pzs1_catalog_shard(path: Path) -> tuple[int, dict[str, dict[str, Any]], dict[str, Any]]:
    raw = path.read_bytes()
    if len(raw) < PZS1_HEADER_SIZE:
        raise ValueError("truncated_header")
    magic, fmt, _schema, _flags, sec_count, generation, payload_bytes, expected_crc = (
        struct.unpack_from(PZS1_HEADER_FMT, raw, 0)
    )
    if magic != PZS1_MAGIC:
        raise ValueError(f"bad_magic:0x{magic:08x}")
    if fmt != PZS1_FORMAT_VERSION:
        raise ValueError(f"format_version_mismatch:{fmt}")

    payload = _decode_bulk_payload(raw, PZS1_HEADER_SIZE)
    if len(payload) != payload_bytes:
        raise ValueError("payload_length_mismatch")
    if (zlib.crc32(payload) & 0xFFFFFFFF) != expected_crc:
        raise ValueError("crc32_mismatch")

    cur = _Pzs1Cursor(payload, 0)
    directory = []
    for _ in range(sec_count):
        sid, sflags, soff, slen = struct.unpack(PZS1_SECTION_FMT, cur._take(PZS1_SECTION_SIZE))
        directory.append((sid, sflags, soff, slen))
    if sec_count > 0 and directory[0][0] == 0:
        str_count = cur.read_u16()
        cur.strings = [cur.read_string() or "" for _ in range(str_count)]

    schema_ver = cur.read_u16()
    gen_ver = cur.read_u16()
    heur_ver = cur.read_u16()
    generated_at = cur.read_string() or ""
    active_mods_hash = cur.read_string() or ""
    sig_ver = cur.read_string() or ""
    game_ver = cur.read_string() or ""
    source_manifest_hash = cur.read_string() or ""
    intrinsic_hash = cur.read_string() or ""

    mod_count = cur.read_u16()
    active_mods = [cur.read_interned() or "" for _ in range(mod_count)]
    group_count = cur.read_u16()

    items: dict[str, dict[str, Any]] = {}
    for g_idx in range(group_count):
        root_cat = cur.read_interned() or "Misc"
        category = cur.read_interned() or "Misc"
        subcategory = cur.read_interned() or "General"
        leaf = cur.read_interned() or "General"
        primary_prefix = cur.read_interned() or ""
        origin = cur.read_interned() or "Vanilla"
        tag_count = cur.read_u8()
        tags = [cur.read_interned() or "" for _ in range(tag_count)]
        item_count = cur.read_u16()
        for _ in range(item_count):
            full_type = cur.read_string() or ""
            score = cur.read_f32()
            stock_min = cur.read_u16()
            stock_max = cur.read_u16()
            vessel_pricing = None
            if cur.read_bool():
                vessel_pricing = {
                    "vesselName": cur.read_interned() or "",
                    "vesselState": cur.read_interned() or "",
                    "capacity": cur.read_f32(),
                    "weight": cur.read_f32(),
                    "vesselFullType": cur.read_interned() or "",
                    "vesselProfile": cur.read_interned() or "",
                    "source": cur.read_interned() or "",
                    "model": cur.read_interned() or "",
                }
            is_actual_liquid = cur.read_bool()
            food_state = cur.read_interned()
            if full_type:
                items[full_type] = {
                    "fullType": full_type,
                    "basePrice": score,
                    "intrinsicScore": score,
                    "stock": {"min": max(0, stock_min), "max": max(0, stock_max)},
                    "tags": list(tags),
                    "origin": origin,
                    "root": root_cat,
                    "category": category,
                    "subcategory": subcategory,
                    "leaf": leaf,
                    "primaryPrefix": primary_prefix,
                    "vesselPricing": vessel_pricing,
                    "isActualLiquid": is_actual_liquid,
                    "foodState": food_state,
                    "path": path.name,
                    "line": g_idx + 1,
                }

    shard_meta = {
        "format": "pzs1-v2",
        "path": str(path),
        "generation": generation,
        "schemaVersion": schema_ver,
        "generatorVersion": gen_ver,
        "pricingHeuristicVersion": heur_ver,
        "generatedAt": generated_at,
        "activeModsHash": active_mods_hash,
        "signatureVersion": sig_ver,
        "gameVersion": game_ver,
        "sourceManifestHash": source_manifest_hash,
        "intrinsicConfigHash": intrinsic_hash,
        "activeMods": active_mods,
        "groupCount": group_count,
    }
    return generation, items, shard_meta


def _try_load_pzs1_catalog(root: Path) -> tuple[dict[str, dict[str, Any]], dict[str, Any]] | None:
    candidates = [root / "catalog.a.bin", root / "catalog.b.bin"]
    existing = [p for p in candidates if p.is_file()]
    if not existing:
        return None

    best: tuple[int, dict[str, dict[str, Any]], dict[str, Any]] | None = None
    errors: list[dict[str, Any]] = []
    for path in existing:
        try:
            decoded = _decode_pzs1_catalog_shard(path)
        except (OSError, ValueError, struct.error) as error:
            errors.append({
                "path": path.name,
                "line": 0,
                "kind": "pzs1",
                "message": str(error),
            })
            continue
        if best is None or decoded[0] > best[0]:
            best = decoded

    if best is None:
        return {}, {
            "directory": str(root),
            "fileCount": len(existing),
            "itemCount": 0,
            "index": {"present": False, "format": "pzs1-v2"},
            "parseErrors": errors,
            "parseErrorCount": len(errors),
        }

    _gen, items, shard_meta = best
    metadata = {
        "directory": str(root),
        "fileCount": 1,
        "itemCount": len(items),
        "index": {
            "present": True,
            "format": "pzs1-v2",
            "path": shard_meta["path"],
            "indexedFileCount": 1,
            "indexedMissingFiles": [],
            "unindexedFileCount": 0,
            "unindexedFiles": [],
            "shard": shard_meta,
        },
        "parseErrors": errors,
        "parseErrorCount": len(errors),
    }
    return items, metadata


def decode_pzs1_world_policy(policy_dir: Path) -> tuple[dict[str, Any] | None, dict[str, Any]]:
    """Decode the highest valid A/B PZS1 v2 MarketSense world policy shard."""
    import json as _json

    root = policy_dir.expanduser().resolve()
    candidates = [root / "policy.a.bin", root / "policy.b.bin"]
    existing = [p for p in candidates if p.is_file()]
    if not existing:
        return None, {"present": False, "directory": str(root)}

    best: tuple[int, dict[str, Any], Path] | None = None
    errors: list[str] = []
    for path in existing:
        try:
            raw = path.read_bytes()
            if len(raw) < PZS1_HEADER_SIZE:
                raise ValueError("truncated_header")
            magic, fmt, _schema, _flags, sec_count, generation, payload_bytes, expected_crc = (
                struct.unpack_from(PZS1_HEADER_FMT, raw, 0)
            )
            if magic != PZS1_MAGIC:
                raise ValueError(f"bad_magic:0x{magic:08x}")
            if fmt != PZS1_FORMAT_VERSION:
                raise ValueError(f"format_version_mismatch:{fmt}")
            payload, crc_input = _decode_bulk_payload(
                raw, PZS1_HEADER_SIZE, return_crc_bytes=True
            )
            if len(payload) != payload_bytes:
                raise ValueError("payload_length_mismatch")
            if (zlib.crc32(crc_input) & 0xFFFFFFFF) != expected_crc:
                raise ValueError("crc32_mismatch")
            cur = _Pzs1Cursor(payload, 0)
            directory = []
            for _ in range(sec_count):
                sid, sflags, soff, slen = struct.unpack(PZS1_SECTION_FMT, cur._take(PZS1_SECTION_SIZE))
                directory.append((sid, sflags, soff, slen))
            if sec_count > 0 and directory[0][0] == 0:
                str_count = cur.read_u16()
                cur.strings = [cur.read_string() or "" for _ in range(str_count)]
            schema_ver = cur.read_u16()
            if schema_ver != 1:
                raise ValueError(f"unsupported_policy_schema:{schema_ver}")
            json_text = cur.read_string() or "{}"
            policy = _json.loads(json_text)
            if not isinstance(policy, dict):
                raise ValueError("policy_not_object")
            if best is None or generation > best[0]:
                best = (generation, policy, path)
        except (OSError, ValueError, struct.error, _json.JSONDecodeError) as error:
            errors.append(f"{path.name}: {error}")

    if best is None:
        return None, {"present": False, "directory": str(root), "errors": errors}
    gen, policy, path = best
    return policy, {"present": True, "path": str(path), "generation": gen, "errors": errors}

def _runtime_files(root: Path) -> tuple[list[Path], dict[str, Any], list[dict[str, Any]]]:
    """Select the text files that the PZ runtime actually loads.

    ``MS_ItemsIndex.txt`` is the runtime manifest.  Falling back to discovered
    text files keeps the reader useful for older/manual fixtures that predate
    the manifest, while an existing manifest is treated as authoritative.
    """

    discovered = sorted(
        (
            path for path in root.rglob("*.txt")
            if path.relative_to(root).as_posix() != RUNTIME_INDEX_NAME
        ),
        key=lambda path: str(path).casefold(),
    )
    discovered_by_relative = {
        path.relative_to(root).as_posix(): path for path in discovered
    }
    index_path = root / RUNTIME_INDEX_NAME
    metadata: dict[str, Any] = {
        "path": str(index_path),
        "present": index_path.exists(),
        "indexedFileCount": 0,
        "indexedMissingFiles": [],
        "unindexedFileCount": 0,
        "unindexedFiles": [],
    }
    errors: list[dict[str, Any]] = []

    if not index_path.exists():
        return discovered, metadata, errors

    try:
        index_source = index_path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        errors.append({
            "path": RUNTIME_INDEX_NAME,
            "line": 0,
            "kind": "index",
            "message": f"Could not read runtime index: {error}",
        })
        return [], metadata, errors

    indexed_names: list[str] = []
    seen_names: set[str] = set()
    for match in re.finditer(r'path\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"', index_source):
        raw_name = match.group(1)
        # Runtime paths are generated as plain slash-separated strings.  Decode
        # the two escapes that can occur without executing the Lua manifest.
        relative_name = raw_name.replace("\\\\", "\\").replace('\\"', '"')
        candidate = (root / relative_name).resolve()
        try:
            candidate.relative_to(root)
        except ValueError:
            errors.append({
                "path": RUNTIME_INDEX_NAME,
                "line": index_source.count("\n", 0, match.start()) + 1,
                "kind": "index",
                "message": f"Runtime index path escapes MS_Items: {relative_name}",
            })
            continue
        normalized_name = candidate.relative_to(root).as_posix()
        if normalized_name in seen_names:
            errors.append({
                "path": RUNTIME_INDEX_NAME,
                "line": index_source.count("\n", 0, match.start()) + 1,
                "kind": "index",
                "message": f"Runtime index lists a file more than once: {normalized_name}",
            })
            continue
        seen_names.add(normalized_name)
        indexed_names.append(normalized_name)

    if not indexed_names:
        errors.append({
            "path": RUNTIME_INDEX_NAME,
            "line": 0,
            "kind": "index",
            "message": "Runtime index contains no readable file entries.",
        })

    selected: list[Path] = []
    missing: list[str] = []
    for relative_name in indexed_names:
        path = discovered_by_relative.get(relative_name)
        if path is None:
            missing.append(relative_name)
            errors.append({
                "path": RUNTIME_INDEX_NAME,
                "line": 0,
                "kind": "index",
                "message": f"Runtime index references missing file: {relative_name}",
            })
            continue
        selected.append(path)

    unindexed = sorted(set(discovered_by_relative) - set(indexed_names))
    metadata["indexedFileCount"] = len(indexed_names)
    metadata["indexedMissingFiles"] = missing
    metadata["unindexedFileCount"] = len(unindexed)
    metadata["unindexedFiles"] = unindexed
    return selected, metadata, errors


def load_runtime_items(runtime_dir: Path) -> tuple[dict[str, dict[str, Any]], dict[str, Any]]:
    """Parse the PZ-generated ``MS_Items/*.txt`` runtime files.

    The parser intentionally reads the grouped text files instead of the Lua
    index. The text files contain the item-level values emitted by MarketSense
    and remain inspectable even when an index was generated by an older
    game/mod version.
    """

    root = runtime_dir.expanduser().resolve()
    if not root.exists():
        raise FileNotFoundError(f"Runtime catalog directory does not exist: {root}")
    if not root.is_dir():
        raise NotADirectoryError(f"Runtime catalog path is not a directory: {root}")

    pzs1_result = _try_load_pzs1_catalog(root)
    if pzs1_result is not None:
        return pzs1_result

    files, index_metadata, index_errors = _runtime_files(root)
    items: dict[str, dict[str, Any]] = {}
    errors: list[dict[str, Any]] = list(index_errors)

    for path in files:
        relative_path = str(path.relative_to(root))
        headers: dict[str, str] = {}
        origin = "Vanilla"
        group_tags: list[str] = []
        try:
            lines = path.read_text(encoding="utf-8").splitlines()
        except (OSError, UnicodeError) as error:
            errors.append({
                "path": relative_path,
                "line": 0,
                "kind": "read",
                "message": str(error),
            })
            continue

        for line_number, raw_line in enumerate(lines, start=1):
            line = raw_line.strip()
            if not line:
                continue
            if line.startswith("#"):
                declaration = line[1:].strip()
                if "=" in declaration:
                    key, value = declaration.split("=", 1)
                    headers[key.strip()] = value.strip()
                continue
            if line.startswith("@"):
                declaration = line[1:]
                if "=" in declaration:
                    key, value = declaration.split("=", 1)
                    key = key.strip()
                    if key == "origin":
                        origin = value.strip() or "Vanilla"
                    elif key == "tags":
                        group_tags = _tags(value)
                continue

            fields = [field.strip() for field in line.split("|")]
            if len(fields) < 4 or not fields[0]:
                errors.append({
                    "path": relative_path,
                    "line": line_number,
                    "kind": "row",
                    "message": "Expected fullType|basePrice|stockMin|stockMax.",
                })
                continue

            full_type = fields[0]
            base_price = _number(fields[1])
            stock_min = _integer(fields[2])
            stock_max = _integer(fields[3])
            if base_price is None or stock_min is None or stock_max is None:
                errors.append({
                    "path": relative_path,
                    "line": line_number,
                    "kind": "value",
                    "fullType": full_type,
                    "message": "Invalid base price or stock value.",
                })
                continue
            if full_type in items:
                errors.append({
                    "path": relative_path,
                    "line": line_number,
                    "kind": "duplicate",
                    "fullType": full_type,
                    "message": "Item appeared in more than one runtime group.",
                })

            items[full_type] = {
                "fullType": full_type,
                "basePrice": base_price,
                "stock": {"min": max(0, stock_min), "max": max(0, stock_max)},
                "tags": list(group_tags),
                "origin": origin,
                "root": _header_value(headers, "root"),
                "category": _header_value(headers, "category"),
                "subcategory": _header_value(headers, "subcategory"),
                "leaf": _header_value(headers, "leaf"),
                "primaryPrefix": _header_value(headers, "primaryPrefix"),
                "path": relative_path,
                "line": line_number,
            }

    metadata = {
        "directory": str(root),
        "fileCount": len(files),
        "itemCount": len(items),
        "index": index_metadata,
        "parseErrors": errors,
        "parseErrorCount": len(errors),
    }
    return items, metadata
