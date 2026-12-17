# The logo

`assets/logo.png` (the app icon and the repository's logo) and `assets/social-preview.png` were made here:

1. **The artwork** was generated locally with [ComfyUI](https://github.com/comfyanonymous/ComfyUI) (GPL-3.0; a tool,
   none of its code is in this project) and openly licensed models, all Apache-2.0:
   - [Z-Image-Turbo](https://huggingface.co/Tongyi-MAI/Z-Image-Turbo) (Tongyi-MAI), `z_image_turbo_bf16.safetensors`
   - its text encoder, Qwen3-4B (Qwen), `qwen_3_4b.safetensors`
   - the FLUX.1 autoencoder (Black Forest Labs), `ae.safetensors`, whose file metadata reads "Apache License 2.0"

   Prompt and seed: `logo.json`; the exact graph: `generate.py` (8 steps, res_multistep, CFG 1, 1024 px).
   `python3 generate.py logo.json` against a ComfyUI on port 8190 makes `logo_master_00001_.png`.
2. **The icon and preview** were cut from it by `make_assets.py` (Pillow): the tile's inside on Apple's icon grid
   (824 px rounded square in 1024 px, transparent corners, drop shadow), and the 1280x640 GitHub social preview, its
   text set in [Inter](https://github.com/rsms/inter) (SIL Open Font License 1.1; the font isn't included here, only
   rendered into the image).
   `python3 make_assets.py logo_master_00001_.png <Inter ttf folder> ../../assets`

The controller is a generic one (a d-pad, four round buttons, one stick), deliberately not any maker's design, and
the images carry no third-party marks. They're covered by this project's MIT license.

GitHub doesn't read the social preview from the repository: upload `assets/social-preview.png` in the repository's
*Settings > General > Social preview*.
