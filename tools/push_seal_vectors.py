#!/usr/bin/env python3
"""Shared vectors of the push relay's sealed boxes (contract/cases/push_seal.json, #13).

Uses the system's libsodium (the reference implementation of crypto_box_seal) through ctypes: no Python package.

    python3 tools/push_seal_vectors.py write   # new file: keys, libsodium boxes, our boxes to fill
    (cd server && UPDATE_PUSH_SEAL=1 cargo test --lib push::seal)   # fills the server's boxes
    python3 tools/push_seal_vectors.py check   # libsodium opens every box, the server's included

`write` draws new libsodium boxes (random ephemeral keys): run it only to change the cases.
"""

import base64
import ctypes
import ctypes.util
import hashlib
import json
import pathlib
import sys

PATH = pathlib.Path(__file__).resolve().parent.parent / "contract" / "cases" / "push_seal.json"

sodium = ctypes.CDLL(ctypes.util.find_library("sodium") or "libsodium.so.23")
assert sodium.sodium_init() >= 0
SEALBYTES = sodium.crypto_box_sealbytes()
assert SEALBYTES == 48


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def unb64(text: str) -> bytes:
    return base64.b64decode(text)


def secret_key(label: str) -> bytes:
    """A fixed X25519 secret key: test keys only."""
    return hashlib.sha256(f"bije push_seal {label}".encode()).digest()


def public_key(sk: bytes) -> bytes:
    pk = ctypes.create_string_buffer(32)
    assert sodium.crypto_scalarmult_base(pk, sk) == 0
    return pk.raw


def seal(pk: bytes, message: bytes) -> bytes:
    out = ctypes.create_string_buffer(len(message) + SEALBYTES)
    assert sodium.crypto_box_seal(out, message, ctypes.c_ulonglong(len(message)), pk) == 0
    return out.raw


def seal_open(pk: bytes, sk: bytes, sealed: bytes):
    out = ctypes.create_string_buffer(max(len(sealed) - SEALBYTES, 1))
    ok = sodium.crypto_box_seal_open(out, sealed, ctypes.c_ulonglong(len(sealed)), pk, sk) == 0
    return out.raw[: len(sealed) - SEALBYTES] if ok else None


def compact(value) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


SERVER = "https://bije.example.org"
PLAINTEXTS = [
    {"server": SERVER, "kind": "message", "title": "Léa dans Famille", "body": "On dîne à 20 h ? 🍝",
     "conversation_id": "0b4c9f0e-6a4e-4d1e-9c55-2f5d1f7d8a01", "message_id": "5f2b8c1d-3e4a-4b6c-8d9e-0f1a2b3c4d5e",
     "seq": 42, "thread_id": "0b4c9f0e-6a4e-4d1e-9c55-2f5d1f7d8a01", "badge": 3},
    {"server": SERVER, "kind": "message", "title": "Rob te mentionne dans Asso", "body": "@Léa tu peux relire ?",
     "conversation_id": "7d1e2f3a-4b5c-4d6e-8f70-81a2b3c4d5e6", "message_id": "9a8b7c6d-5e4f-4a3b-9c2d-1e0f9a8b7c6d",
     "seq": 7, "thread_id": "7d1e2f3a-4b5c-4d6e-8f70-81a2b3c4d5e6"},
    {"server": SERVER, "kind": "bijou", "title": "💎 Les 30 ans de Rob", "body": "Tony t'invite : samedi 19 h",
     "bijou_id": "c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f", "thread_id": "bijou-c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f", "badge": 1},
    {"server": SERVER, "kind": "read", "badge": 0},
]


def write():
    keys = [{"name": name, "secret_key": b64(secret_key(name)), "public_key": b64(public_key(secret_key(name)))}
            for name in ("alice-iphone", "bob-android")]
    pk = {k["name"]: unb64(k["public_key"]) for k in keys}
    boxes = []
    for i, plaintext in enumerate(PLAINTEXTS):
        key = keys[i % 2]["name"]
        text = compact(plaintext)
        boxes.append({"producer": "bije-server", "key": key, "plaintext": text,
                      "ephemeral_secret_key": b64(secret_key(f"ephemeral {i}")), "sealed": ""})
        boxes.append({"producer": "libsodium", "key": key, "plaintext": text,
                      "sealed": b64(seal(pk[key], text.encode()))})
    sealed_for_alice = seal(pk["alice-iphone"], compact(PLAINTEXTS[0]).encode())
    tampered = bytearray(sealed_for_alice)
    tampered[-1] ^= 1
    doc = {
        "about": (
            "Boîtes scellées des notifications passées par le relais (#13) : libsodium crypto_box_seal "
            "(X25519 + XSalsa20-Poly1305). sealed = base64(clé publique éphémère (32 octets) ‖ étiquette (16) ‖ "
            "texte chiffré), nonce = BLAKE2b-192(clé éphémère ‖ clé du destinataire). Toutes les valeurs binaires "
            "en base64 standard avec remplissage. Le texte clair est le JSON (UTF-8, compact) que le serveur scelle. "
            "producer bije-server : reproduit octet pour octet depuis ephemeral_secret_key (tests du serveur) ; "
            "libsodium : produit par la bibliothèque de référence (tools/push_seal_vectors.py). Chaque client doit "
            "ouvrir chaque boîte de boxes avec la clé secrète de key et retrouver plaintext, et refuser celles de "
            "must_not_open. Clés de test uniquement."
        ),
        "keys": keys,
        "boxes": boxes,
        "must_not_open": [
            {"why": "scellée pour alice-iphone", "key": "bob-android", "sealed": b64(sealed_for_alice)},
            {"why": "dernier octet modifié", "key": "alice-iphone", "sealed": b64(bytes(tampered))},
            {"why": "trop courte", "key": "alice-iphone", "sealed": b64(sealed_for_alice[:40])},
        ],
    }
    PATH.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n")


def check():
    doc = json.loads(PATH.read_text())
    keys = {k["name"]: (unb64(k["public_key"]), unb64(k["secret_key"])) for k in doc["keys"]}
    for name, (pk, sk) in keys.items():
        assert public_key(sk) == pk, name
    for box in doc["boxes"]:
        pk, sk = keys[box["key"]]
        opened = seal_open(pk, sk, unb64(box["sealed"]))
        assert opened is not None and opened.decode() == box["plaintext"], box
    for bad in doc["must_not_open"]:
        pk, sk = keys[bad["key"]]
        assert seal_open(pk, sk, unb64(bad["sealed"])) is None, bad["why"]
    producers = sorted({b["producer"] for b in doc["boxes"]})
    print(f"libsodium opens all {len(doc['boxes'])} boxes ({', '.join(producers)}) and refuses {len(doc['must_not_open'])}")


if __name__ == "__main__":
    {"write": write, "check": check}[sys.argv[1] if len(sys.argv) > 1 else "check"]()
