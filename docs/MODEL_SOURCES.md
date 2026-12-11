# Model sources and redistribution

InsBirding source code is distributed under [AGPL-3.0](../LICENSE). Model assets are published separately in versioned GitHub Releases, with per-file SHA-256 hashes pinned in `App/Resources/model-manifest.json`.

## BioCLIP classifier

- Source: [Imageomics BioCLIP 2.5 ViT-H/14](https://huggingface.co/imageomics/bioclip-2.5-vith14).
- Pinned revision: `6e3d04e3d6522012c88181085c5ae666e14c45cd`.
- Upstream model card declares MIT. The BioCLIP training code license is reproduced in `licenses/BIOCLIP-MIT.txt`.
- InsBirding converts the image encoder and an aligned vocabulary of 10,785 global bird entries to Core ML FP16. Transformation code: `tools/convert_bioclip_coreml.py`.
- The released classifier includes its bird text vectors. Consumers do not need to regenerate embeddings to use these exact assets.

## Bird detector

- Source: [Ultralytics YOLO26s](https://docs.ultralytics.com/models/yolo26/).
- Exported with Ultralytics 8.4.233 / coremltools 9.0; 960 × 960, FP16, end-to-end output.
- Upstream license: [AGPL-3.0](licenses/ULTRALYTICS-AGPL-3.0.txt). The complete application source and transformation scripts are available in this repository under AGPL-3.0.
- Export script: `tools/refine_local_detector.py`; release packing script: `tools/package_model_release.py`.

## Labels

`bird_labels.json` contains only scientific, English and Chinese species names and optional eBird species codes. The row order matches the classifier logits. Common-name/code alignment uses the [eBird taxonomy](https://ebird.org/science/use-ebird-data/the-ebird-taxonomy) and the BioCLIP vocabulary. The file does not contain photographs, locations, observations, account data or credentials. Taxonomies may differ; an eBird code is not an assertion that an observation is ready to submit.

## Release layout

Portable `.mlpackage` sources are split into their original files, plus the label JSON. The app verifies every byte against the bundled manifest, reconstructs the packages and compiles them for the current device. No device-specific compiled cache, test image, training image or personal record is included. `SHA256SUMS`, this notice and the licenses accompany the release.
