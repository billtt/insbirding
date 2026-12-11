"""Import JPEGs from an explicitly supplied directory into a development FTP receiver."""
import argparse
from ftplib import FTP
import json
import os
from pathlib import Path
import time


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True, help="Receiver address displayed in the app")
    parser.add_argument("--photos", type=Path, required=True, help="Authorized JPEG directory; no recursive scan")
    parser.add_argument("--port", type=int, default=2121)
    parser.add_argument("--username", default="1")
    parser.add_argument("--password", default=os.environ.get("INSBIRDING_FTP_PASSWORD", "1"))
    parser.add_argument("--output", type=Path, default=root / "work/local-pipeline/ftp-replay.json")
    args = parser.parse_args()
    if not args.photos.is_dir():
        parser.error("--photos must be an existing, authorized directory")
    files = sorted(path for path in args.photos.iterdir() if path.is_file() and path.suffix.lower() in (".jpg", ".jpeg"))
    if not files:
        parser.error("No JPEG files in the selected directory")
    rows = []
    with FTP() as ftp:
        ftp.connect(args.host, args.port, timeout=60)
        ftp.login(args.username, args.password)
        ftp.set_pasv(True)
        for path in files:
            start = time.perf_counter()
            with path.open("rb") as source:
                reply = ftp.storbinary("STOR " + path.name, source, blocksize=256 * 1024)
            rows.append({"file": path.name, "bytes": path.stat().st_size, "seconds": time.perf_counter() - start, "reply": reply})
            print(path.name, reply, round(rows[-1]["seconds"], 2), flush=True)
        ftp.quit()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(rows, indent=2))


if __name__ == "__main__":
    main()
