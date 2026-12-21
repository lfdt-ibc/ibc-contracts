"""Minimal protobuf wire-format reader (no schema, no dependencies).

Only what the verifier needs: varints, length-delimited fields, fixed32/64.
Field numbers are taken from Canton 3.8.1's .proto files (see README for the list).
"""
from __future__ import annotations


def read_varint(b: bytes, i: int) -> tuple[int, int]:
    shift = 0
    out = 0
    while True:
        c = b[i]
        i += 1
        out |= (c & 0x7F) << shift
        if not c & 0x80:
            return out, i
        shift += 7


def parse(b: bytes) -> list[tuple[int, int, object]]:
    """Returns [(field_number, wire_type, value)] in wire order. Length-delimited values are bytes."""
    i, out = 0, []
    while i < len(b):
        key, i = read_varint(b, i)
        fn, wt = key >> 3, key & 7
        if wt == 0:
            v, i = read_varint(b, i)
        elif wt == 1:
            v, i = b[i:i + 8], i + 8
        elif wt == 2:
            n, i = read_varint(b, i)
            v, i = b[i:i + n], i + n
        elif wt == 5:
            v, i = b[i:i + 4], i + 4
        else:
            raise ValueError(f"unsupported wire type {wt} at {i}")
        out.append((fn, wt, v))
    if i != len(b):
        raise ValueError("trailing bytes")
    return out


def all_of(msg, fn):
    return [v for (f, _, v) in msg if f == fn]


def one(msg, fn, default=None):
    vs = all_of(msg, fn)
    if len(vs) > 1:
        raise ValueError(f"field {fn} repeated")
    return vs[0] if vs else default


def unwrap_versioned(b: bytes) -> tuple[bytes, int]:
    """com.digitalasset.canton.version.v1.UntypedVersionedMessage { bytes data = 1; int32 version = 2; }"""
    m = parse(b)
    return one(m, 1, b""), one(m, 2, 0)


def field_offset(b: bytes, fn: int) -> tuple[int, int]:
    """Byte offset and length of the (single) length-delimited field fn's payload within b."""
    i = 0
    while i < len(b):
        key, j = read_varint(b, i)
        f, wt = key >> 3, key & 7
        if wt == 2:
            n, k = read_varint(b, j)
            if f == fn:
                return k, n
            i = k + n
        elif wt == 0:
            _, i = read_varint(b, j)
        elif wt == 1:
            i = j + 8
        elif wt == 5:
            i = j + 4
        else:
            raise ValueError("bad wire type")
    raise KeyError(fn)
