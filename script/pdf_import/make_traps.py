#!/usr/bin/env python3
"""PDF pièges du banc de l'import PDF (V2 point 16 ; revue pi-M1, pi-M2, pi-M4), écrits octet par octet, sans
dépendance : reproductibles (python3 script/pdf_import/make_traps.py, depuis la racine du dépôt).
  92_mixte          page 1 en texte, page 2 = une image pleine page sans couche texte (page « scannée »)
  93_bombe_image    une image déclarée 20 000 × 20 000 (400 millions de pixels) dans ~50 Ko, et une ligne de texte
  94_mot_de_passe   chiffré (RC4 40 bits, révision 2) avec un mot de passe d'ouverture
  95_tronque        10_reglement_interieur.pdf coupé à 55 % (téléchargement interrompu)
  96_corrompu       01_titres.pdf dont 4 Ko au milieu sont remplacés par des octets aléatoires (graine fixe)
"""
import hashlib, random, zlib
from pathlib import Path

DIR = Path("spec/fixtures/pdf_import")
PAD = bytes.fromhex("28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A")


def rc4(key, data):
    s = list(range(256)); j = 0
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) % 256; s[i], s[j] = s[j], s[i]
    out = bytearray(); i = j = 0
    for b in data:
        i = (i + 1) % 256; j = (j + s[i]) % 256; s[i], s[j] = s[j], s[i]
        out.append(b ^ s[(s[i] + s[j]) % 256])
    return bytes(out)


def build(objects, encrypt=None):
    """objects : liste de (dictionnaire en texte, flux ou None) ; l'objet 1 est le catalogue."""
    fid = hashlib.md5(b"seuil-banc-" + str(len(objects)).encode()).digest()
    key = None
    extra = []
    if encrypt:
        user, owner, perms = encrypt
        padded = lambda p: (p.encode() + PAD)[:32]
        o = rc4(hashlib.md5(padded(owner)).digest()[:5], padded(user))
        key = hashlib.md5(padded(user) + o + perms.to_bytes(4, "little", signed=True) + fid).digest()[:5]
        u = rc4(key, PAD)
        extra.append((f"<< /Filter /Standard /V 1 /R 2 /O <{o.hex()}> /U <{u.hex()}> /P {perms} >>", None))
    allobjs = objects + extra
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for n, (d, stream) in enumerate(allobjs, start=1):
        offsets.append(len(out))
        if stream is not None:
            data = stream
            if key and n <= len(objects):
                data = rc4(hashlib.md5(key + n.to_bytes(3, "little") + b"\0\0").digest()[:10], data)
            out += f"{n} 0 obj\n{d[:-2]} /Length {len(data)} >>\nstream\n".encode() + data + b"\nendstream\nendobj\n"
        else:
            out += f"{n} 0 obj\n{d}\nendobj\n".encode()
    xref = len(out)
    out += f"xref\n0 {len(allobjs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode()
    enc = f" /Encrypt {len(allobjs)} 0 R" if encrypt else ""
    out += f"trailer\n<< /Size {len(allobjs) + 1} /Root 1 0 R /ID [<{fid.hex()}> <{fid.hex()}>]{enc} >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


FONT = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"


def text(lines, y=760):
    ops = ["BT /F1 12 Tf 72 %d Td 16 TL" % y] + [f"({line.encode('cp1252').decode('latin-1')}) '" for line in lines] + ["ET"]
    return "\n".join(ops).encode("latin-1")


def pages(contents, images=None):
    """contents : un flux par page ; images : {indice de page: (largeur, hauteur, données Flate)}."""
    images = images or {}
    n = len(contents)
    objs = [("<< /Type /Catalog /Pages 2 0 R >>", None), (None, None), (FONT, None)]
    kids = []
    for i, content in enumerate(contents):
        page_no = len(objs) + 1
        kids.append(f"{page_no} 0 R")
        xobj = ""
        if i in images:
            xobj = f" /XObject << /Im1 {page_no + 2} 0 R >>"
        objs.append((f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >>{xobj} >> /Contents {page_no + 1} 0 R >>", None))
        objs.append(("<< >>", content))
        if i in images:
            w, h, data, bpc = images[i]
            objs.append((f"<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceGray /BitsPerComponent {bpc} /Filter /FlateDecode >>", data))
    objs[1] = (f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {n} >>", None)
    return objs


def main():
    # 92 : page 2 = image 600 × 840 (bandes grises, comme une page photographiée), aucune couche texte.
    w, h = 600, 840
    raw = b"".join(b"\xff" * w if (y // 12) % 2 else bytes((180 + (x % 60)) for x in range(w)) for y in range(h))
    p1 = text(["Consignes d'accueil des visiteurs.", "Cette page est en texte : elle est reprise.", "La page suivante est une image numerisee."])
    p2 = b"q 595 0 0 842 0 0 cm /Im1 Do Q"
    (DIR / "92_mixte.pdf").write_bytes(build(pages([p1, p2], {1: (w, h, zlib.compress(raw, 9), 8)})))

    # 93 : 20 000 × 20 000 en 1 bit par pixel = 50 Mo de zéros, ~50 Ko compressés.
    bomb = zlib.compress(bytes(20000 * 20000 // 8), 9)
    p = text(["Texte avec une image geante a cote."]) + b"\nq 200 0 0 200 72 400 cm /Im1 Do Q"
    (DIR / "93_bombe_image.pdf").write_bytes(build(pages([p], {0: (20000, 20000, bomb, 1)})))

    # 94 : mot de passe d'ouverture « secret ».
    (DIR / "94_mot_de_passe.pdf").write_bytes(build(pages([text(["Document confidentiel protege."])]), encrypt=("secret", "proprietaire", -44)))

    # 95 et 96 : abîmés à partir de PDF du banc.
    src = (DIR / "10_reglement_interieur.pdf").read_bytes()
    (DIR / "95_tronque.pdf").write_bytes(src[: int(len(src) * 0.55)])
    src = bytearray((DIR / "01_titres.pdf").read_bytes())
    rnd = random.Random(16)
    mid = len(src) // 2
    src[mid : mid + 4096] = bytes(rnd.randrange(256) for _ in range(4096))
    (DIR / "96_corrompu.pdf").write_bytes(bytes(src))
    for f in sorted(DIR.glob("9[2-6]_*.pdf")):
        print(f.name, f.stat().st_size)


main()
