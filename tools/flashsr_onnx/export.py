"""Export one FlashSR component to ONNX per process (keeps RAM to one model).

usage: python export.py <encoder|unet|decoder|vocoder> <upstream> <split> [out_dir]
  upstream: checkout of https://github.com/jakeoneijk/FlashSR_Inference (commit 2292814)
  split:    directory written by split_weights.py from the weights on Hugging Face
            (datasets/jakeoneijk/FlashSR_weights)
Run once per component. Shapes are fixed to one 5.12 s window (512 mel frames).
The outputs are fsr_<component>.onnx, published in the model-data-flashsr-1 release.
See docs/super-resolution.md.
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import numpy as np  # noqa: E402
import torch  # noqa: E402
import torch.nn as nn  # noqa: E402

import fsr  # noqa: E402

FRAMES = fsr.SEG // fsr.HOP  # 512


class MelFrontEnd(nn.Module):
    """UtilAudioMelSpec.get_hifigan_mel_spec as convolutions (no STFT op)."""

    def __init__(self):
        super().__init__()
        n = fsr.MEL['nfft']
        self.pad = (n - fsr.HOP) // 2
        k = torch.arange(n, dtype=torch.float64)
        f = torch.arange(n // 2 + 1, dtype=torch.float64)
        win = torch.hann_window(n, dtype=torch.float64)
        ang = 2 * np.pi * f[:, None] * k[None, :] / n
        basis = torch.cat([torch.cos(ang) * win, -torch.sin(ang) * win])  # [2F, n]
        self.register_buffer('basis', basis.float()[:, None, :])
        self.register_buffer('mel_basis', fsr.mel_util().mel_basis_tensor.clone())
        self.nbin = n // 2 + 1

    def forward(self, wav):  # [1, S] normalized
        x = nn.functional.pad(wav[:, None, :], (self.pad, self.pad), mode='reflect')
        spec = nn.functional.conv1d(x, self.basis, stride=fsr.HOP)  # [1, 2F, T]
        re, im = spec[:, :self.nbin], spec[:, self.nbin:]
        mag = torch.sqrt(re * re + im * im)
        mel = torch.matmul(self.mel_basis, mag)  # [1, 256, T]
        return torch.log(torch.clamp(mel, min=1e-5)).transpose(1, 2)[:, None]  # [1,1,T,256]


class Encode(nn.Module):
    """normalized 48 kHz wav [1, S] -> z [1,16,T/8,32] (posterior mean * scale)."""

    def __init__(self):
        super().__init__()
        self.mel = MelFrontEnd()
        self.enc = fsr.vae_encoder()

    def forward(self, wav):
        mu, _ = torch.chunk(self.enc(self.mel(wav)), 2, dim=1)
        return mu * fsr.SCALE_Z


class Unet(nn.Module):
    """z, x_T -> x0 (one DPM-Solver step at t=999, v-prediction)."""

    def __init__(self):
        super().__init__()
        self.m, ac = fsr.unet()
        for mod in self.m.modules():  # gradient checkpointing (autograd.Function) cannot be traced
            for attr in ('checkpoint', 'use_checkpoint'):
                if isinstance(getattr(mod, attr, None), bool):
                    setattr(mod, attr, False)
        a = ac[fsr.T_LAST]
        self.a, self.s = float(a.sqrt()), float((1 - a).sqrt())

    def forward(self, z, noise):
        t = torch.full((1,), fsr.T_LAST, dtype=torch.long)
        return self.a * noise - self.s * self.m(noise, t, z)


class Decode(nn.Module):
    """x0 -> high-res log-mel [1, 256, T]."""

    def __init__(self):
        super().__init__()
        self.dec = fsr.vae_decoder()

    def forward(self, x0):
        return self.dec(x0 / fsr.SCALE_Z).squeeze(1).transpose(1, 2)


def patch_alias_free():
    """Depthwise filters with filter.expand(C) cannot be exported; fold channels into the batch
    and convolve with the single [1,1,K] filter instead (same arithmetic)."""
    import torch.nn.functional as F
    from FlashSR.BigVGAN.alias_free_torch.filter import LowPassFilter1d
    from FlashSR.BigVGAN.alias_free_torch.resample import UpSample1d

    orig_up = UpSample1d.forward

    def up(self, x):
        """Polyphase form of the stride-2 transposed conv (ORT's ConvTranspose is slow here).
        y[2q+r] = sum_j x[q-j] f[r+2j]  ->  one Conv1d with a [ratio,1,K/ratio] kernel."""
        b, c, t = x.shape
        r, k = self.ratio, self.kernel_size
        if not hasattr(self, 'poly'):
            f = self.filter[0, 0]                                     # [K]
            taps = k // r
            w = torch.stack([f[p + r * (taps - 1 - torch.arange(taps))] for p in range(r)])
            self.poly = (r * w)[:, None, :].contiguous()             # [r,1,K/r], ratio folded in
        x = F.pad(x, (self.pad, self.pad), mode='replicate').reshape(b * c, 1, -1)
        z = F.conv1d(x, self.poly)                                    # [BC, r, L-K/r+1]
        z = z.transpose(1, 2).reshape(b * c, -1)                      # interleave phases
        off = self.pad_left - r * (k // r - 1)
        return z[:, off:off + r * t].reshape(b, c, t * r)

    def low(self, x):
        b, c, t = x.shape
        if self.padding:
            x = F.pad(x, (self.pad_left, self.pad_right), mode=self.padding_mode)
        out = F.conv1d(x.reshape(b * c, 1, -1), self.filter, stride=self.stride)
        return out.reshape(b, c, -1)

    # self-test against the upstream implementation
    u = UpSample1d(2, 12)
    x = torch.randn(2, 3, 50)
    ref = orig_up(u, x)
    got = up(u, x)
    assert ref.shape == got.shape and (ref - got).abs().max() < 1e-5, (ref.shape, got.shape)

    UpSample1d.forward = up
    LowPassFilter1d.forward = low


class Vocoder(nn.Module):
    """mel [1,256,T], normalized lr wav [1, T*480] -> normalized hr wav [1, T*480]."""

    def __init__(self):
        super().__init__()
        patch_alias_free()
        self.v = fsr.vocoder()
        self.v.remove_weight_norm()

    def forward(self, mel, wav):
        return self.v(mel, wav)['pred_hr_audio']


def main():
    which, upstream, split = sys.argv[1:4]
    out_dir = sys.argv[4] if len(sys.argv) > 4 else 'onnx'
    fsr.init(upstream, split)
    os.makedirs(out_dir, exist_ok=True)
    torch.set_grad_enabled(False)
    t = time.time()
    if which == 'encoder':
        m, args, names, outs = Encode(), (torch.zeros(1, fsr.SEG),), ['wav'], ['z']
    elif which == 'unet':
        z = torch.zeros(1, 16, FRAMES // 8, 32)
        m, args, names, outs = Unet(), (z, z), ['z', 'noise'], ['x0']
    elif which == 'decoder':
        m, args, names, outs = Decode(), (torch.zeros(1, 16, FRAMES // 8, 32),), ['x0'], ['mel']
    elif which == 'vocoder':
        m, args, names, outs = (Vocoder(), (torch.zeros(1, 256, FRAMES), torch.zeros(1, fsr.SEG)),
                                ['mel', 'wav'], ['out'])
    else:
        raise SystemExit(which)
    m.eval()
    print(f'built {time.time() - t:.1f}s', flush=True)
    path = f'{out_dir}/fsr_{which}.onnx'
    torch.onnx.export(m, args, path, input_names=names, output_names=outs,
                      opset_version=17, dynamo=False, do_constant_folding=True)
    print(f'exported {path} {os.path.getsize(path) / 1e6:.0f}MB in {time.time() - t:.1f}s')


if __name__ == '__main__':
    main()
