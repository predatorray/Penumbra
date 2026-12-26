#!/usr/bin/env python3
"""Convert MI-GAN (Picsart AI Research, MIT) to the Core ML package Penumbra bundles.

    pip install torch==2.7.0 coremltools==9.0 onnx onnxruntime numpy pillow
    python Tools/models/convert_migan.py            # writes Penumbra/Models/MIGAN512.mlpackage

The published ONNX file is the source of the weights; the network definition comes from the
upstream repository. Before converting, the rebuilt PyTorch network is compared with ONNX Runtime
on a random input so a bad weight mapping fails loudly here rather than on a phone.
"""
import argparse, hashlib, importlib.util, pathlib, urllib.request

import numpy as np
import onnx
import onnxruntime
import torch
from onnx import numpy_helper

SOURCE_URL = ("https://raw.githubusercontent.com/Picsart-AI-Research/MI-GAN/"
              "2b793c5ece43f4253e32d4afc257120a5deed6f5/lib/model_zoo/migan_inference.py")
ONNX_URL = "https://huggingface.co/andraniksargsyan/migan/resolve/406830d0fa/migan.onnx"
ONNX_SHA256 = "593eba0b7e04730f1b61c0a3cbca68d97d8d6a7ff5c6a44a7b9d7fcd880fc5ae"
SIZE = 512


def fetch(url, path, sha256=None):
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        urllib.request.urlretrieve(url, path)
    if sha256 and hashlib.sha256(path.read_bytes()).hexdigest() != sha256:
        raise SystemExit(f"{path} does not match its pinned checksum")
    return path


def load_generator(source, onnx_path):
    spec = importlib.util.spec_from_file_location("migan_inference", source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    net = module.Generator(SIZE).eval()

    graph = onnx.load(str(onnx_path)).graph
    tensors = {i.name: numpy_helper.to_array(i) for i in graph.initializer}
    for node in graph.node:
        if node.op_type == "Constant":
            for a in node.attribute:
                if a.name == "value":
                    tensors[node.output[0]] = numpy_helper.to_array(a.t)

    # The exporter folded `noise_const * noise_strength` into one constant per layer. They are the
    # only square 2-D tensors that feed an Add, and they appear in graph order.
    noise = [tensors[i] for n in graph.node if n.op_type == "Add" for i in n.input
             if i in tensors and tensors[i].ndim == 2 and tensors[i].shape[0] == tensors[i].shape[1]]
    state = net.state_dict()
    noise_layers = [k[: -len(".noise_const")] for k in state if k.endswith(".noise_const")]
    if len(noise) != len(noise_layers):
        raise SystemExit(f"expected {len(noise_layers)} noise maps, found {len(noise)}")
    for layer, value in zip(noise_layers, noise):
        assert value.shape == tuple(state[layer + ".noise_const"].shape), layer
        state[layer + ".noise_const"] = torch.tensor(value)
        state[layer + ".noise_strength"] = torch.tensor(1.0)
    for key in state:
        if "noise_" not in key:
            state[key] = torch.tensor(tensors["model." + key])
    net.load_state_dict(state)
    return net


class Eraser(torch.nn.Module):
    """RGB (0-255) + hole mask (255 = remove) in, completed RGB (0-255) out."""

    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, image, mask):
        known = 1.0 - torch.clamp(mask / 255.0, 0.0, 1.0)
        rgb = image / 127.5 - 1.0
        generated = self.net(torch.cat([known - 0.5, rgb * known], dim=1))
        generated = torch.clamp(generated, -1.0, 1.0)
        return (rgb * known + generated * (1.0 - known) + 1.0) * 127.5


def verify(model, onnx_path):
    rng = np.random.default_rng(7)
    image = rng.integers(0, 256, (1, 3, SIZE, SIZE), dtype=np.uint8)
    hole = np.zeros((1, 1, SIZE, SIZE), dtype=np.uint8)
    hole[..., 160:330, 200:360] = 255
    session = onnxruntime.InferenceSession(str(onnx_path), providers=["CPUExecutionProvider"])
    # Upstream's mask convention is inverted: 255 marks pixels to keep.
    expected = session.run(None, {"image": image, "mask": 255 - hole})[0].astype(np.float32)
    with torch.no_grad():
        actual = model(torch.tensor(image).float(), torch.tensor(hole).float()).numpy()
    inside = np.broadcast_to(hole > 0, expected.shape)
    error = np.abs(actual - expected)[inside]
    print(f"vs ONNX Runtime inside the hole: mean {error.mean():.3f}, max {error.max():.3f} (of 255)")
    if error.mean() > 1.0:
        raise SystemExit("weight mapping is wrong; refusing to convert")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cache", type=pathlib.Path, default=pathlib.Path(".model-cache"))
    parser.add_argument("--out", type=pathlib.Path,
                        default=pathlib.Path("Penumbra/Models/MIGAN512.mlpackage"))
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()

    source = fetch(SOURCE_URL, args.cache / "migan_inference.py")
    weights = fetch(ONNX_URL, args.cache / "migan.onnx", ONNX_SHA256)
    model = Eraser(load_generator(source, weights)).eval()
    verify(model, weights)
    if args.check_only:
        return

    import coremltools as ct
    example = (torch.rand(1, 3, SIZE, SIZE) * 255, torch.zeros(1, 1, SIZE, SIZE))
    traced = torch.jit.trace(model, example)
    package = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=example[0].shape, color_layout=ct.colorlayout.RGB),
                ct.ImageType(name="mask", shape=example[1].shape, color_layout=ct.colorlayout.GRAYSCALE)],
        outputs=[ct.ImageType(name="result", color_layout=ct.colorlayout.RGB)],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    package.author = "Picsart AI Research (MI-GAN), converted for Penumbra"
    package.license = "MIT"
    package.short_description = "Fills the masked area of a 512x512 photo."
    package.input_description["image"] = "Photo crop"
    package.input_description["mask"] = "White marks the pixels to replace"
    package.output_description["result"] = "Photo crop with the masked pixels filled in"
    package.save(str(args.out))
    size = sum(f.stat().st_size for f in args.out.rglob("*") if f.is_file())
    print(f"wrote {args.out} ({size / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
