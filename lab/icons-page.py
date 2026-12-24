import pathlib, struct, sys, zlib
folder = pathlib.Path(sys.argv[1])
def png(name, side, colour):
    rows = b"".join(b"\0" + bytes(c for x in range(side) for c in (*colour, 255)) for _ in range(side))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    (folder / name).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
png("small-16.png", 16, (220, 30, 30))
png("sharp-32.png", 32, (20, 160, 60))
(folder / "icons.html").write_text('<!doctype html><title>Two icons</title><link rel="icon" sizes="32x32" href="sharp-32.png"><link rel="icon" sizes="16x16" href="small-16.png"><body style="font:700 40px sans-serif">green = 32 px, red = 16 px')
(folder / "plain.html").write_text("<!doctype html><title>Plain</title>plain")
