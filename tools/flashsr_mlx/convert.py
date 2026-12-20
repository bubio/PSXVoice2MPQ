"""Official FlashSR weights (flashsr-onnx/weights/split, Apache-2.0) -> MLX layout for the vendored
speech-swift modules. One component at a time; fp32.

usage: python -I convert.py params.json <split_dir> <out_dir>
  params.json: parameter names and shapes of the Swift modules, regenerated with
    `swift run -c release fsr-tool dump params.json` in native/flashsr_mlx (TOOLCHAINS as in build.sh)
  split_dir: vae_encoder/vae_decoder/unet/vocoder.safetensors split from the official checkpoint
  - weight norm (weight_g, weight_v) folded into weight
  - PyTorch -> MLX conv layout: Conv2d [O,I,kh,kw]->[O,kh,kw,I], Conv1d [O,I,k]->[O,k,I],
    ConvTranspose1d [I,O,k]->[O,k,I]; FIR filter buffers unchanged
  - nn.Sequential slots get a `.layers.` segment (same rule as FlashSR.swift remapTSeqKeys)
Every converted tensor must match the Swift module's shape exactly.
"""
import json
import os
import sys

import numpy as np
from safetensors.numpy import load_file, save_file

PARENTS = {'middle_block', 'time_embed', 'out', 'in_layers', 'emb_layers', 'out_layers', 'to_out', 'net'}
ARRAY_PARENTS = {'input_blocks', 'output_blocks', 'downsamples', 'ups'}


def remap(key):
    p = key.split('.')
    out, i = [], 0
    while i < len(p):
        out.append(p[i])
        if p[i] in ARRAY_PARENTS and i + 2 < len(p) and p[i + 1].isdigit() and p[i + 2].isdigit():
            out += [p[i + 1], 'layers']
            i += 2
            continue
        if p[i] in PARENTS and i + 1 < len(p) and p[i + 1].isdigit():
            out.append('layers')
        i += 1
    return '.'.join(out)


def fold_weight_norm(sd):
    for k in [k for k in sd if k.endswith('.weight_g')]:
        base = k[:-len('_g')]
        g, v = sd.pop(k), sd.pop(base + '_v')
        n = np.sqrt((v.astype(np.float64) ** 2).sum(axis=tuple(range(1, v.ndim)), keepdims=True))
        sd[base] = (g * v / n).astype(np.float32)
    return sd


def to_mlx(key, w, want):
    if list(w.shape) == want and (w.ndim < 3 or key.endswith('filter')):
        return w
    if w.ndim == 4:
        w = w.transpose(0, 2, 3, 1)
    elif w.ndim == 3:
        a = w.transpose(0, 2, 1)
        b = w.transpose(1, 2, 0)  # ConvTranspose1d
        is_t = '.ups.' in '.' + key
        w = b if is_t else a
    assert list(w.shape) == want, (key, w.shape, want)
    return np.ascontiguousarray(w)


def main():
    params, split, out = sys.argv[1:4]
    want_all = json.load(open(params))
    os.makedirs(out, exist_ok=True)
    for comp, files in [('vae', ['vae_encoder', 'vae_decoder']), ('ldm', ['unet']), ('voc', ['vocoder'])]:
        sd = {}
        for f in files:
            sd.update(load_file(f'{split}/{f}.safetensors'))
        extra = {k: sd.pop(k) for k in list(sd) if k.startswith('__')}
        sd = fold_weight_norm(sd)
        want = want_all[comp]
        res = {}
        for k, w in sd.items():
            mk = remap(k)
            assert mk in want, (comp, k, mk)
            res[mk] = to_mlx(mk, w.astype(np.float32), want[mk])
        missing = set(want) - set(res)
        assert not missing, (comp, sorted(missing)[:5])
        for k, v in extra.items():
            res[k] = v.astype(np.float64).astype(np.float32) if k != '__alphas_cumprod' else v.astype(np.float32)
        save_file(res, f'{out}/{comp}.safetensors')
        print(comp, len(res), 'tensors', sum(v.nbytes for v in res.values()) / 1e6, 'MB', flush=True)
        del sd, res


if __name__ == '__main__':
    main()
