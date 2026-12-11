"""Legacy 640-input comparison on explicitly supplied photos; exports a 640 model."""
import argparse
import json
import time
from pathlib import Path


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--photo", type=Path, action="append", required=True, help="Authorized photo; repeat for multiple photos")
    parser.add_argument("--weights-dir", type=Path, default=root / "work/local-pipeline")
    parser.add_argument("--output", type=Path, default=root / "work/local-pipeline/detector-comparison.json")
    parser.add_argument("--device", default="mps")
    args = parser.parse_args()
    weights = [args.weights_dir / (name + ".pt") for name in ("yolo26n", "yolo26s")]
    for path in [*weights, *args.photo]:
        if not path.is_file():
            parser.error(f"File does not exist: {path}")
    from ultralytics import YOLO
    args.output.parent.mkdir(parents=True, exist_ok=True)
    summary = {}
    for path in weights:
        model = YOLO(str(path))
        rows = []
        for photo in args.photo:
            start = time.perf_counter()
            result = model(str(photo), device=args.device, imgsz=640, conf=.25, classes=[14], verbose=False)[0]
            rows.append({"file": photo.name, "seconds": time.perf_counter() - start, "boxes": result.boxes.xyxy.cpu().tolist(), "scores": result.boxes.conf.cpu().tolist(), "dimensions": result.orig_shape})
        summary[path.stem] = rows
        args.output.write_text(json.dumps(summary, indent=2, ensure_ascii=False))
        print(path.stem, "counts", [len(row["boxes"]) for row in rows], flush=True)
    print(model.export(format="coreml", half=True, imgsz=640, nms=True, conf=.25, iou=.5), flush=True)


if __name__ == "__main__":
    main()
