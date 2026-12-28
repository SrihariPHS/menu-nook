# Makes the PDFs that the Book checks read, in the folder it is given.
import hashlib, sys

PAD = bytes.fromhex("28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A")


def rc4(key, data):
    s, j, out = list(range(256)), 0, bytearray()
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) % 256
        s[i], s[j] = s[j], s[i]
    i = j = 0
    for b in data:
        i = (i + 1) % 256
        j = (j + s[i]) % 256
        s[i], s[j] = s[j], s[i]
        out.append(b ^ s[(s[i] + s[j]) % 256])
    return bytes(out)


def pdf(title, pages, password=None):
    ident, key, lock = b"0123456789abcdef", None, ""
    if password:  # the oldest way there is, which every reader knows
        user = (password.encode() + PAD)[:32]
        owner = rc4(hashlib.md5(user).digest()[:5], user)
        key = hashlib.md5(user + owner + (-4).to_bytes(4, "little", signed=True) + ident).digest()[:5]
        lock = f"<</Filter/Standard/V 1/R 2/O<{owner.hex()}>/U<{rc4(key, PAD).hex()}>/P -4>>"

    def hidden(n, data):
        return rc4(hashlib.md5(key + n.to_bytes(3, "little") + b"\0\0").digest()[:10], data) if key else data

    kids = " ".join(f"{3 + 2 * i} 0 R" for i in range(pages))
    objects = [b"<</Type/Catalog/Pages 2 0 R>>", f"<</Type/Pages/Count {pages}/Kids[{kids}]>>".encode()]
    font = "<</Font<</F1<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>>>>>"
    for i in range(pages):
        n = 4 + 2 * i
        words = f"BT /F1 40 Tf 72 640 Td (Page {i + 1} of {title}) Tj ET".encode()
        objects.append(f"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents {n} 0 R/Resources{font}>>".encode())
        objects.append(f"<</Length {len(words)}>>stream\n".encode() + hidden(n, words) + b"\nendstream")
    info = len(objects) + 1
    objects.append(f"<</Title<{hidden(info, title.encode()).hex()}>>>".encode())
    more = f"/Info {info} 0 R/ID[<{ident.hex()}><{ident.hex()}>]"
    if lock:
        objects.append(lock.encode())
        more += f"/Encrypt {len(objects)} 0 R"
    out, at = b"%PDF-1.4\n", []
    for i, o in enumerate(objects):
        at.append(len(out))
        out += f"{i + 1} 0 obj\n".encode() + o + b"\nendobj\n"
    table = "".join(f"{a:010d} 00000 n \n" for a in at)
    end = f"xref\n0 {len(at) + 1}\n0000000000 65535 f \n{table}trailer<</Size {len(at) + 1}/Root 1 0 R{more}>>\nstartxref\n{len(out)}\n%%EOF"
    return out + end.encode()


for name, data in {
    "dune.pdf": pdf("Dune", 12),
    "emma.pdf": pdf("Emma", 5),
    "locked.pdf": pdf("Locked", 3, "dune"),
    "bad.pdf": b"not a book",
}.items():
    with open(f"{sys.argv[1]}/{name}", "wb") as f:
        f.write(data)
