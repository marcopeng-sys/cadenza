#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""P3-R1 diagnostic: locate ALACSpecificConfig via the MP4 box hierarchy.

Never searches the whole file for the 'alac' string. Walks:
  moov -> trak -> mdia -> minf -> stbl -> stsd -> alac(sample entry) -> alac(config)
Prints ffprobe reference params, raw config bytes, and the standard
ALACSpecificConfig fields (after the 4-byte FullBox version/flags).

This is a diagnostic only; the production parser is the C code in tp_mp4.c.
"""
import struct
import subprocess
import sys


def boxes(data, start, end):
    p = start
    while p + 8 <= end:
        size = struct.unpack(">I", data[p:p + 4])[0]
        typ = data[p + 4:p + 8].decode("latin1")
        hdr = 8
        if size == 1:
            size = struct.unpack(">Q", data[p + 8:p + 16])[0]
            hdr = 16
        elif size == 0:
            size = end - p
        if size < hdr or p + size > end:
            break
        yield (typ, p + hdr, p + size)
        p += size


def find_alac_config(data):
    for typ, ps, pe in boxes(data, 0, len(data)):
        if typ != "moov":
            continue
        for t2, p2, e2 in boxes(data, ps, pe):
            if t2 != "trak":
                continue
            for t3, p3, e3 in boxes(data, p2, e2):
                if t3 != "mdia":
                    continue
                for t4, p4, e4 in boxes(data, p3, e3):
                    if t4 != "minf":
                        continue
                    for t5, p5, e5 in boxes(data, p4, e4):
                        if t5 != "stbl":
                            continue
                        for t6, p6, e6 in boxes(data, p5, e5):
                            if t6 != "stsd":
                                continue
                            q = p6 + 8  # version/flags + entry_count
                            for t7, p7, e7 in boxes(data, q, e6):
                                if t7 != "alac":
                                    continue
                                # alac sample entry: 8 hdr + 6 reserved + 2 dri + 12 audio fields
                                cfgstart = p7 + 28
                                for t8, p8, e8 in boxes(data, cfgstart, e7):
                                    if t8 == "alac":
                                        return p8, e8
    return None


def main():
    if len(sys.argv) < 2:
        print("usage: inspect_alac.py <sample.m4a> [more...]")
        return 2
    for fn in sys.argv[1:]:
        print("===", fn, "===")
        data = open(fn, "rb").read()
        try:
            ref = subprocess.check_output(
                ["ffprobe", "-v", "error", "-select_streams", "a:0",
                 "-show_entries", "stream=sample_rate,channels,bits_per_raw_sample",
                 "-of", "default=nw=1", fn], text=True)
            print("ffprobe reference:\n" + ref.strip())
        except Exception as e:
            print("ffprobe unavailable:", e)
        r = find_alac_config(data)
        if not r:
            print("NO ALAC CONFIG BOX FOUND (via box hierarchy)")
            continue
        ps, pe = r
        cfg = data[ps:pe]
        print("config payload len", len(cfg), "offset", ps)
        print("raw: " + " ".join("%02x" % b for b in cfg[:28]))
        if len(cfg) < 4 + 24:
            print("CONFIG TOO SHORT")
            continue
        vb = cfg[4:]  # skip 4-byte FullBox version/flags
        print("after version/flags: " + " ".join("%02x" % b for b in vb[:24]))
        print("frameLength      =", struct.unpack(">I", vb[0:4])[0])
        print("compatibleVersion=", vb[4])
        print("bitDepth         =", vb[5])
        print("numChannels      =", vb[9])
        print("avgBitRate       =", struct.unpack(">I", vb[16:20])[0])
        print("sampleRate       =", (struct.unpack(">I", vb[20:24])[0]) & 0x00FFFFFF)
    return 0


if __name__ == "__main__":
    sys.exit(main())
