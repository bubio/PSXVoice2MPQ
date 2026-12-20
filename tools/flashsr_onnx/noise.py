"""Position-keyed Gaussian noise for the UNet's x_T, identical in numpy and Dart.

noise(seed, t0, n) -> float32 [1, 16, n, 32] for absolute latent frames t0..t0+n-1
(t0 may be negative: the first window starts before the file).
  counter = ((t + 2**20) * 16 + c) * 32 + f        (t: latent frame, c: channel, f: mel bin / 8)
  h = splitmix64((seed << 48) | counter)
  u1 = ((h >> 32) + 1) / 2**32  in (0, 1],  u2 = (h & 0xffffffff) / 2**32
  z = sqrt(-2 ln u1) * cos(2 pi u2)                 (float64, then float32)
"""
import numpy as np

M64 = np.uint64(0xFFFFFFFFFFFFFFFF)


def splitmix64(x):
    with np.errstate(over='ignore'):
        z = x + np.uint64(0x9E3779B97F4A7C15)
        z = (z ^ (z >> np.uint64(30))) * np.uint64(0xBF58476D1CE4E5B9)
        z = (z ^ (z >> np.uint64(27))) * np.uint64(0x94D049BB133111EB)
        return z ^ (z >> np.uint64(31))


def noise(seed, t0, n):
    t = np.arange(t0, t0 + n, dtype=np.int64)[None, :, None] + 2 ** 20
    c = np.arange(16, dtype=np.int64)[:, None, None]
    f = np.arange(32, dtype=np.int64)[None, None, :]
    counter = ((t * 16 + c) * 32 + f).astype(np.uint64)
    h = splitmix64((np.uint64(seed) << np.uint64(48)) | counter)
    u1 = ((h >> np.uint64(32)).astype(np.float64) + 1) / 2 ** 32
    u2 = (h & np.uint64(0xFFFFFFFF)).astype(np.float64) / 2 ** 32
    return (np.sqrt(-2 * np.log(u1)) * np.cos(2 * np.pi * u2)).astype(np.float32)[None]


if __name__ == "__main__":  # statistics and golden values
    from scipy import stats
    z = noise(0, -8, 4000).ravel().astype(np.float64)
    print('n', z.size, 'mean %.4f std %.4f skew %.4f kurt %.4f' % (z.mean(), z.std(), stats.skew(z), stats.kurtosis(z)))
    print('KS vs N(0,1): p = %.3f' % stats.kstest(z, 'norm').pvalue)
    # neighbouring values must be uncorrelated
    a = noise(0, 0, 1000)[0]
    print('corr t/t+1 %.4f  c/c+1 %.4f  f/f+1 %.4f' % (np.corrcoef(a[:, :-1].ravel(), a[:, 1:].ravel())[0, 1],
          np.corrcoef(a[:-1].ravel(), a[1:].ravel())[0, 1], np.corrcoef(a[..., :-1].ravel(), a[..., 1:].ravel())[0, 1]))
    # slicing is consistent
    assert np.array_equal(noise(0, -8, 100)[:, :, 58:], noise(0, 50, 42))
    print('golden', noise(0, -8, 2)[0, :2, :, :3].ravel().tolist())
