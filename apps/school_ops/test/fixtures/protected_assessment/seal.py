"""Make ephemeral signed-license keys and seal only the synthetic learner sheets."""

import sys
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


def main(backend, output, forms):
    sys.path.insert(0, backend)
    from license import seal

    directory = Path(output)
    signer = Ed25519PrivateKey.generate()
    secret_key = AESGCM.generate_key(bit_length=256)
    (directory / "school.key").write_bytes(signer.private_bytes_raw())
    (directory / "school.pub").write_bytes(signer.public_key().public_bytes_raw())
    (directory / "product.key").write_bytes(secret_key)

    for source in forms:
        path = Path(source)
        (directory / (path.stem + ".sealed")).write_bytes(seal(secret_key, path.read_bytes()))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
