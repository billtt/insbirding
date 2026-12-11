"""Export the 960-input detector, optionally comparing explicitly supplied photos."""
import argparse
from pathlib import Path


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--weights", type=Path, default=root / "work/local-pipeline/yolo26s.pt")
    parser.add_argument("--photo", type=Path, action="append", default=[], help="Authorized photo; repeat for multiple photos")
    parser.add_argument("--device", default="mps")
    args = parser.parse_args()
    for path in [args.weights, *args.photo]:
        if not path.is_file():
            parser.error(f"File does not exist: {path}")
    from ultralytics import YOLO
    model = YOLO(str(args.weights))
    for photo in args.photo:
        for size in [640, 960]:
            result = model(str(photo), imgsz=size, rect=False, conf=.15, classes=[14], device=args.device, verbose=False)[0]
            print(photo.name, "size", size, "scores", result.boxes.conf.cpu().tolist(), "boxes", result.boxes.xyxy.cpu().tolist(), flush=True)
    print(model.export(format="coreml", quantize=16, imgsz=960, nms=False), flush=True)


if __name__ == "__main__":
    main()
