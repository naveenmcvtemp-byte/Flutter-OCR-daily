#!/usr/bin/env python3
"""Train the handwritten-digit model for OCR Daily. Runs on GitHub Actions.

Classes: 0-9 (MNIST handwriting) plus '+' and 'x' (drawn synthetically).
MNIST digits are turned into pen-like binary shapes of many thicknesses and
sizes, then into the network input with to_input(), which is an exact copy of
toMnist() in lib/digit_model.dart, so phone and training see the same thing.

Outputs (folder given as argument, default model_out/):
  digits.bin          float32 little-endian weights, layer by layer
  digit_samples.json  test samples + expected results (Dart parity test)
Fails (exit 1) if test accuracy is below 96 %.
"""
import json
import math
import os
import sys

import numpy as np
from scipy import ndimage
import tensorflow as tf

OUT = sys.argv[1] if len(sys.argv) > 1 else "model_out"
LABELS = list("0123456789") + ["+", "x"]
K = 4  # supersampling per axis in to_input()
rng = np.random.default_rng(7)
tf.keras.utils.set_random_seed(7)


def to_input(mask):
    """Binary char mask (H x W, 1 = ink, cropped to the ink) -> 28x28 float.
    MUST stay identical to toMnist() in lib/digit_model.dart."""
    H, W = mask.shape
    s = 20.0 / max(H, W)
    th = min(20, max(1, int(math.floor(H * s + 0.5))))
    tw = min(20, max(1, int(math.floor(W * s + 0.5))))
    ii = np.repeat(np.arange(th), K)
    aa = np.tile(np.arange(K), th)
    sy = np.minimum(np.floor((ii + (aa + 0.5) / K) * H / th).astype(int), H - 1)
    jj = np.repeat(np.arange(tw), K)
    bb = np.tile(np.arange(K), tw)
    sx = np.minimum(np.floor((jj + (bb + 0.5) / K) * W / tw).astype(int), W - 1)
    acc = mask[np.ix_(sy, sx)].astype(np.int64).reshape(th, K, tw, K).sum(axis=(1, 3))
    small = np.minimum(1.0, acc / (K * K) * 2.0)
    total = 0.0
    sum_y = 0.0
    sum_x = 0.0
    for i in range(th):  # same summation order as Dart
        for j in range(tw):
            v = small[i, j]
            total += v
            sum_y += v * i
            sum_x += v * j
    if total > 0:
        cy, cx = sum_y / total, sum_x / total
    else:
        cy, cx = (th - 1) / 2.0, (tw - 1) / 2.0
    top = min(max(int(math.floor(14 - cy + 0.5)), 0), 28 - th)
    left = min(max(int(math.floor(14 - cx + 0.5)), 0), 28 - tw)
    out = np.zeros((28, 28), dtype=np.float64)
    out[top:top + th, left:left + tw] = small
    return out


def crop(m):
    ys, xs = np.nonzero(m)
    if len(ys) == 0:
        return None
    return m[ys.min():ys.max() + 1, xs.min():xs.max() + 1]


def resize_to_height(m, h):
    f = h / m.shape[0]
    r = ndimage.zoom(m.astype(np.float32), f, order=1) > 0.5
    return crop(r)


def pen(m, thin_max=4, thick_max=2):
    """Random pen thickness: erode (thinner) or dilate (thicker)."""
    r = int(rng.integers(-thin_max, thick_max + 1))
    if r < 0:
        e = ndimage.binary_erosion(m, iterations=-r)
        if e.sum() > 40:
            m = e
    elif r > 0:
        m = ndimage.binary_dilation(m, iterations=r)
    return m


def from_mnist(img):
    big = ndimage.zoom(img.astype(np.float32) / 255.0, 4, order=1) > 0.5  # 112x112
    m = pen(big)
    ang = rng.uniform(-10, 10)
    m = ndimage.rotate(m.astype(np.float32), ang, reshape=True, order=0) > 0.5
    m = crop(m)
    if m is None:
        return None
    m = resize_to_height(m, int(rng.integers(14, 91)))
    return None if m is None else m.astype(np.uint8)


def segment(yy, xx, p0, p1, width):
    d = np.array(p1, float) - np.array(p0, float)
    t = ((yy - p0[0]) * d[0] + (xx - p0[1]) * d[1]) / max(d @ d, 1e-9)
    t = np.clip(t, 0, 1)
    py, px = p0[0] + t * d[0], p0[1] + t * d[1]
    return (yy - py) ** 2 + (xx - px) ** 2 <= (width / 2.0) ** 2


def synth(kind):
    yy, xx = np.mgrid[0:112, 0:112].astype(float)
    c = 56 + rng.uniform(-6, 6, size=2)
    w = rng.uniform(5, 14)
    m = np.zeros((112, 112), bool)
    base = 0.0 if kind == "+" else 45.0
    for k in range(2):
        ang = math.radians(base + 90 * k + rng.uniform(-12, 12))
        half = rng.uniform(22, 45)
        dy, dx = math.sin(ang) * half, math.cos(ang) * half
        m |= segment(yy, xx, (c[0] - dy, c[1] - dx), (c[0] + dy, c[1] + dx), w)
    m = crop(m)
    m = resize_to_height(m, int(rng.integers(12, 61)))
    return None if m is None else m.astype(np.uint8)


def build(images, labels, n_synth, copies=1):
    xs, ys, masks = [], [], []
    for _ in range(copies):
        for img, lab in zip(images, labels):
            m = from_mnist(img)
            if m is None:
                continue
            masks.append(m)
            xs.append(to_input(m))
            ys.append(int(lab))
    for kind, lab in (("+", 10), ("x", 11)):
        for _ in range(n_synth):
            m = synth(kind)
            if m is None:
                continue
            masks.append(m)
            xs.append(to_input(m))
            ys.append(lab)
    return np.array(xs, np.float32)[..., None], np.array(ys, np.int64), masks


def main():
    os.makedirs(OUT, exist_ok=True)
    (xtr, ytr), (xte, yte) = tf.keras.datasets.mnist.load_data()
    print("preparing training data ...", flush=True)
    Xtr, Ytr, _ = build(xtr, ytr, 12000, copies=2)
    order = rng.permutation(len(Ytr))  # mixed, so the validation part has every class
    Xtr, Ytr = Xtr[order], Ytr[order]
    print("preparing test data ...", flush=True)
    Xte, Yte, Mte = build(xte, yte, 1000)
    print("train", Xtr.shape, "test", Xte.shape, flush=True)

    model = tf.keras.Sequential([
        tf.keras.layers.Input((28, 28, 1)),
        tf.keras.layers.Conv2D(16, 3, padding="same", activation="relu"),
        tf.keras.layers.MaxPooling2D(2),
        tf.keras.layers.Conv2D(32, 3, padding="same", activation="relu"),
        tf.keras.layers.MaxPooling2D(2),
        tf.keras.layers.Flatten(),
        tf.keras.layers.Dropout(0.3),
        tf.keras.layers.Dense(64, activation="relu"),
        tf.keras.layers.Dense(len(LABELS), activation="softmax"),
    ])
    model.compile(optimizer="adam", loss="sparse_categorical_crossentropy", metrics=["accuracy"])
    model.fit(Xtr, Ytr, epochs=15, batch_size=128, validation_split=0.05, verbose=2)

    probs = model.predict(Xte, verbose=0)
    pred = probs.argmax(axis=1)
    acc = float((pred == Yte).mean())
    print(f"TEST ACCURACY: {acc:.4f}")
    for k, name in enumerate(LABELS):
        sel = Yte == k
        print(f"  {name}: {float((pred[sel] == k).mean()):.3f}  ({int(sel.sum())})")

    # weights: conv1 k,b  conv2 k,b  dense1 k,b  dense2 k,b  (Keras layouts)
    with open(os.path.join(OUT, "digits.bin"), "wb") as f:
        for w in model.get_weights():
            f.write(np.asarray(w, dtype="<f4").tobytes(order="C"))

    pick = rng.choice(len(Mte), size=30, replace=False)
    samples = []
    for i in pick:
        m = Mte[int(i)]
        samples.append({
            "label": int(Yte[i]),
            "mask": ["".join(str(int(v)) for v in row) for row in m],
            "input": [round(float(v), 7) for v in Xte[i, :, :, 0].ravel()],
            "probs": [round(float(v), 7) for v in probs[i]],
        })
    with open(os.path.join(OUT, "digit_samples.json"), "w") as f:
        json.dump({"labels": LABELS, "accuracy": acc, "samples": samples}, f)

    if acc < 0.96:
        print(f"::error::Digit model accuracy {acc:.4f} is below 0.96")
        sys.exit(1)


if __name__ == "__main__":
    main()
