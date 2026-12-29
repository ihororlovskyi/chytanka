"""Local HolosTTS voices for Chytanka. Reads JSON lines, writes sized WAV data."""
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

import mlx.core as mx
import numpy as np
import torch
from holos_mlx import HolosTTS
from ipa_uk import ipa
from ukrainian_word_stress import Stressifier

# Every length of a sentence leaves buffers of its own. Without a limit they grew to 46 GB in 40 sentences.
mx.set_cache_limit(256 * 1024 * 1024)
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


def pieces(text, limit=240):
  """A longer sentence is read in parts: 3000 characters at once take 7 GB."""
  # A word longer than a part, such as an address, is cut and nothing of it is lost.
  words = [word[i:i + limit] for word in text.split() for i in range(0, len(word), limit)]
  while words:
    size = length = 0
    while size < len(words) and (size == 0 or length + len(words[size]) <= limit):
      length += len(words[size]) + 1
      size += 1
    if size < len(words):
      # Prefer the last pause of the second half to a cut between any two words.
      size = next((i for i in range(size, size // 2, -1) if words[i - 1][-1] in ",;:-–—"), size)
    yield " ".join(words[:size])
    words = words[size:]


def speak(text, voice):
  phones = ipa(stress(text))
  if not any(c.isalpha() for c in phones):
    return np.zeros(model.sample_rate // 10)
  samples = np.asarray(model.generate(phones, voice=voice)).flatten()
  peak = float(np.max(np.abs(samples)))
  assert np.isfinite(samples).all() and peak > 0.001
  return samples * min(12, 0.9 / peak)


for line in sys.stdin:
  request = json.loads(line)
  voice = resolve(request["voice"])
  parts = [speak(text, voice) for text in pieces(request["text"])]
  samples = np.concatenate(parts or [np.zeros(model.sample_rate // 10)])
  buffer = io.BytesIO()
  with wave.open(buffer, "wb") as wav:
    wav.setparams((1, 2, model.sample_rate, 0, "NONE", "NONE"))
    wav.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
  audio = buffer.getvalue()
  out.write(len(audio).to_bytes(4, "big") + audio)
  out.flush()
