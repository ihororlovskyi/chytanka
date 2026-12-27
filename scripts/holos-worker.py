"""Local HolosTTS voices for a private Dev build. Reads JSON lines, writes sized WAV data."""
import io
import json
import os
import pathlib
import sqlite3
import sys
import wave

runtime, model_dir, library = sys.argv[1:4]
os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1",
                  STANZA_RESOURCES_DIR=os.path.join(runtime, "stanza"),
                  HF_HOME=os.path.join(runtime, "hf"))
# Libraries may print; only audio may reach the app.
out = os.fdopen(os.dup(1), "wb")
os.dup2(2, 1)

import numpy as np
import torch
from holos_mlx import HolosTTS
from ipa_uk import ipa
from ukrainian_word_stress import Stressifier

torch.set_num_threads(2)
stress = Stressifier()
model = HolosTTS(model_dir)


def resolve(name):
  """A preset name, or the vector of a personal profile. An unknown name raises:
  another voice is never used instead."""
  if name in model.list_voices():
    return name
  # Read on every request, so a profile replaced or deleted in Holosy takes effect at once.
  db = sqlite3.connect(pathlib.Path(library).as_uri() + "?mode=ro", uri=True)
  try:
    [(vector,)] = db.execute("SELECT vector FROM voices WHERE name = ?", (name,)).fetchall()
  finally:
    db.close()
  vector = np.frombuffer(vector, "<f4")
  assert len(vector) == 256 and np.isfinite(vector).all()
  return vector


for line in sys.stdin:
  request = json.loads(line)
  voice = resolve(request["voice"])
  phones = ipa(stress(" ".join(request["text"].split())))
  if any(c.isalpha() for c in phones):
    samples = np.asarray(model.generate(phones, voice=voice)).flatten()
    peak = float(np.max(np.abs(samples)))
    assert np.isfinite(samples).all() and peak > 0.001
    samples = samples * min(12, 0.9 / peak)
  else:
    samples = np.zeros(model.sample_rate // 10)
  buffer = io.BytesIO()
  with wave.open(buffer, "wb") as wav:
    wav.setparams((1, 2, model.sample_rate, 0, "NONE", "NONE"))
    wav.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
  audio = buffer.getvalue()
  out.write(len(audio).to_bytes(4, "big") + audio)
  out.flush()
