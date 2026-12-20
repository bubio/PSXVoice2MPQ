"""Builders that construct one FlashSR component at a time from weights/split/*.safetensors.

Only the requested component is built and loaded, so a process never holds more than one
model. Upstream classes are reused unchanged.
"""
import os
import sys

import torch
import torch.nn as nn
from safetensors.torch import load_file

SPLIT = None  # set by init()


def init(upstream, split):
    """upstream: checkout of jakeoneijk/FlashSR_Inference (commit 2292814);
    split: directory written by split_weights.py."""
    global SPLIT
    sys.path.insert(0, os.path.abspath(upstream))
    SPLIT = os.path.join(split, '')

SEG = 245760          # samples per window at 48 kHz (5.12 s)
HOP = 480
SCALE_Z = 0.3342      # VAEWrapper.scale_factor_z
T_LAST = 999          # 1 step, trailing spacing

DDCONFIG = dict(attn_resolutions=[], ch=128, ch_mult=[1, 2, 4, 8], double_z=True,
                downsample_time=False, dropout=0.1, in_channels=1, mel_bins=256,
                num_res_blocks=2, out_ch=1, resolution=256, z_channels=16)
EMBED_DIM = 16
MEL = dict(nfft=2048, hop_size=480, sample_rate=48000, mel_size=256,
           frequency_min=20, frequency_max=24000)


def _load(module, name, strict=True):
    sd = load_file(SPLIT + name)
    extra = {k: sd.pop(k) for k in list(sd) if k.startswith('__')}
    module.load_state_dict(sd, strict=strict, assign=True)  # no second copy of the weights
    del sd
    return module.eval(), extra


class VaeEncoder(nn.Module):
    """log-mel [B,1,T,256] -> posterior moments [B,32,T/8,32]."""

    def __init__(self):
        super().__init__()
        from FlashSR.AudioSR.EncoderDecoder import Encoder
        self.encoder = Encoder(**DDCONFIG)
        self.quant_conv = nn.Conv2d(2 * DDCONFIG['z_channels'], 2 * EMBED_DIM, 1)

    def forward(self, mel):
        return self.quant_conv(self.encoder(mel))


class VaeDecoder(nn.Module):
    """z (unscaled) [B,16,T/8,32] -> log-mel [B,1,T,256]."""

    def __init__(self):
        super().__init__()
        from FlashSR.AudioSR.EncoderDecoder import Decoder
        self.decoder = Decoder(**DDCONFIG)
        self.post_quant_conv = nn.Conv2d(EMBED_DIM, DDCONFIG['z_channels'], 1)

    def forward(self, z):
        return self.decoder(self.post_quant_conv(z))


def vae_encoder():
    return _load(VaeEncoder(), 'vae_encoder.safetensors')[0]


def vae_decoder():
    return _load(VaeDecoder(), 'vae_decoder.safetensors')[0]


def unet():
    """Returns (AudioSRUnet, alphas_cumprod)."""
    from FlashSR.AudioSR.AudioSRUnet import AudioSRUnet
    m, extra = _load(AudioSRUnet(), 'unet.safetensors')
    return m, extra['__alphas_cumprod']


def vocoder():
    from FlashSR.SRVocoder import SRVocoder
    return _load(SRVocoder(), 'vocoder.safetensors')[0]


def mel_util():
    from TorchJaekwon.Util.UtilAudioMelSpec import UtilAudioMelSpec
    return UtilAudioMelSpec(**MEL)


def normalize_wav(w, mean=None, peak=None):
    """VAEWrapper.normalize_wav, optionally with given (file-wide) statistics."""
    if mean is None:
        mean = w.mean(dim=-1, keepdim=True)
    w = w - mean
    if peak is None:
        peak = w.abs().amax(dim=-1, keepdim=True)
    return w / (peak + 1e-8) * 0.5, mean, peak


def denormalize_wav(w, mean, peak):
    return w * 2.0 * (peak + 1e-8) + mean
