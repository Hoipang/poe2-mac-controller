"""Queue Z-Image Turbo text-to-image jobs on a local ComfyUI (port 8190) and wait. usage: generate.py prompts.json [size]"""
import json, sys, time, urllib.request
SIZE = int(sys.argv[2]) if len(sys.argv) > 2 else 1024
API = "http://127.0.0.1:8190"
def post(path, body):
    r = urllib.request.Request(API + path, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r))
def graph(prompt, seed, prefix, w=1024, h=1024):
    w = h = SIZE
    return {
        "1": {"class_type": "UNETLoader", "inputs": {"unet_name": "z_image_turbo_bf16.safetensors", "weight_dtype": "default"}},
        "2": {"class_type": "ModelSamplingAuraFlow", "inputs": {"model": ["1", 0], "shift": 3.0}},
        "3": {"class_type": "CLIPLoader", "inputs": {"clip_name": "qwen_3_4b.safetensors", "type": "lumina2", "device": "default"}},
        "4": {"class_type": "CLIPTextEncode", "inputs": {"clip": ["3", 0], "text": prompt}},
        "5": {"class_type": "ConditioningZeroOut", "inputs": {"conditioning": ["4", 0]}},
        "6": {"class_type": "EmptySD3LatentImage", "inputs": {"width": w, "height": h, "batch_size": 1}},
        "7": {"class_type": "KSampler", "inputs": {"model": ["2", 0], "positive": ["4", 0], "negative": ["5", 0], "latent_image": ["6", 0],
              "seed": seed, "steps": 8, "cfg": 1.0, "sampler_name": "res_multistep", "scheduler": "simple", "denoise": 1.0}},
        "8": {"class_type": "VAELoader", "inputs": {"vae_name": "ae.safetensors"}},
        "9": {"class_type": "VAEDecode", "inputs": {"samples": ["7", 0], "vae": ["8", 0]}},
        "10": {"class_type": "SaveImage", "inputs": {"images": ["9", 0], "filename_prefix": prefix}},
    }
jobs = json.load(open(sys.argv[1]))
ids = []
for j in jobs:
    r = post("/prompt", {"prompt": graph(j["prompt"], j["seed"], j["name"])})
    ids.append((j["name"], r["prompt_id"]))
t = time.time()
for name, pid in ids:
    while True:
        h = json.load(urllib.request.urlopen(f"{API}/history/{pid}"))
        if pid in h:
            st = h[pid].get("status", {})
            outs = [i["filename"] for n in h[pid]["outputs"].values() for i in n.get("images", [])]
            print(f"{name}: {st.get('status_str')} {outs} at {time.time()-t:.0f}s", flush=True)
            break
        time.sleep(2)
