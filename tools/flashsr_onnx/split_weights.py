"""Split the upstream .pth files into one safetensors file per component.

usage: python split_weights.py <weights dir>   (holds vae.pth, student_ldm.pth, sr_vocoder.pth)

Reads each checkpoint with mmap (no full copy in RAM), drops weights FlashSR never uses
(the AudioSR HiFi-GAN vocoder inside vae.pth), and writes:
  <weights dir>/split/vae_encoder.safetensors  encoder.*, quant_conv.*
  <weights dir>/split/vae_decoder.safetensors  decoder.*, post_quant_conv.*
  <weights dir>/split/unet.safetensors         model.* of student_ldm (prefix removed) + alphas_cumprod
  <weights dir>/split/vocoder.safetensors      sr_vocoder.pth
Weight-norm parametrizations are kept as stored (weight_g / weight_v); the loaders rebuild them.
"""
import gc
import os
import sys
from collections import Counter

import torch
from safetensors.torch import save_file

W = os.path.join(sys.argv[1], '')
OUT = W + 'split/'
os.makedirs(OUT, exist_ok=True)


def load(name):
    return torch.load(W + name, map_location='cpu', mmap=True, weights_only=True)


def save(sd, name):
    sd = {k: v.contiguous() for k, v in sd.items()}
    n = sum(v.numel() for v in sd.values())
    save_file(sd, OUT + name)
    print(f'{name}: {len(sd)} tensors, {n / 1e6:.1f}M params', flush=True)


def prefixes(sd):
    return Counter(k.split('.')[0] for k in sd)


sd = load('vae.pth')
print('vae.pth', dict(prefixes(sd)))
save({k: v for k, v in sd.items() if k.startswith(('encoder.', 'quant_conv.'))}, 'vae_encoder.safetensors')
save({k: v for k, v in sd.items() if k.startswith(('decoder.', 'post_quant_conv.'))}, 'vae_decoder.safetensors')
del sd
gc.collect()

sd = load('student_ldm.pth')
print('student_ldm.pth', dict(prefixes(sd)))
unet = {k[len('model.'):]: v for k, v in sd.items() if k.startswith('model.')}
unet['__alphas_cumprod'] = sd['alphas_cumprod'].float()
save(unet, 'unet.safetensors')
del sd, unet
gc.collect()

sd = load('sr_vocoder.pth')
print('sr_vocoder.pth', dict(prefixes(sd)))
save(dict(sd), 'vocoder.safetensors')
