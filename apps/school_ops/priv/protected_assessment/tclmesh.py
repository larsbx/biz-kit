"""Trusted host adapter for TclMesh's school-signed assessment grant."""

import base64
import hashlib
import sys
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey


def main(args):
    (backend_dir, db, deployment, signing_key, verification_key, product_key,
     attempt, holder, expires_at, artifact, expected_form_digest) = args
    sys.path.insert(0, backend_dir)
    from license import Ledger, Refused, assessment_message

    try:
        ledger = Ledger(db, deployment)
        ledger.initialize()
        ciphertext = Path(artifact).read_bytes()
        message = assessment_message({
            "type": "tclmesh.assessment.v1",
            "deployment": deployment,
            "license_id": attempt,
            "language_id": attempt,
            "holder": holder,
            "expires_at": int(expires_at),
            "artifact_sha256": hashlib.sha256(ciphertext).hexdigest(),
        })
        signer = Ed25519PrivateKey.from_private_bytes(Path(signing_key).read_bytes())
        ledger.issue_assessment(message, signer.sign(message), Path(verification_key).read_bytes())
        questions = ledger.decrypt(attempt, attempt, ciphertext, [(attempt, holder)],
                                   Path(product_key).read_bytes(), assessment=True)
        if hashlib.sha256(questions).hexdigest() != expected_form_digest:
            return 1
        questions.decode("utf-8")
    except Refused as error:
        if str(error) == "EXPIRED":
            print("EXPIRED")
        return 1
    except (OSError, ValueError):
        return 1

    print("ok " + base64.b64encode(questions).decode("ascii"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
