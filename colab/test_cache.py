"""Run the notebook's actual resume and packaging cells without a GPU."""

import json
import os
from pathlib import Path
import tempfile
import time
import unittest
import zipfile


class NotebookCacheTest(unittest.TestCase):
    def test_switch_models_and_resume(self):
        notebook = json.loads(Path(__file__).with_name("super_resolution.ipynb").read_text())
        cells = ["".join(cell["source"]) for cell in notebook["cells"]]
        process = next(cell for cell in cells if cell.startswith("# @title Process"))
        package = next(cell for cell in cells if cell.startswith("# @title Output"))
        with tempfile.TemporaryDirectory() as work:
            source = Path(work, "sr_input.zip")
            digest = "a" * 64
            name = f"wav/{digest}.wav"
            with zipfile.ZipFile(source, "w") as archive:
                archive.writestr(name, b"input")
            legacy = Path(work, "out", digest + ".wav")
            legacy.parent.mkdir()
            legacy.write_bytes(b"unknown model")
            calls = []

            def restore(audio):
                calls.append(env["PIPELINE_MODEL"])
                return env["PIPELINE_MODEL"].encode() + audio

            env = dict(os=os, zipfile=zipfile, json=json, time=time, WORK=work,
                       INPUT=source, IN_COLAB=False, USE_DRIVE=False,
                       read_wav=bytes, wav_bytes=bytes, restore=restore)
            for model in ("voicefixer-v1", "flashsr-v1", "voicefixer-v1"):
                manifest = {"modelId": model, "files": [{"name": "test", "sha256": digest}]}
                env.update(MODEL_ID=model, PIPELINE_MODEL=model, manifest=manifest)
                exec(process, env)
                exec(package, env)
                with zipfile.ZipFile(env["OUTPUT"]) as archive:
                    self.assertEqual(archive.read(name), model.encode() + b"input")
                    self.assertEqual(json.loads(archive.read("manifest.json")), manifest)
            self.assertEqual(calls, ["voicefixer-v1", "flashsr-v1"])
            env["PIPELINE_MODEL"] = "flashsr-v1"
            with self.assertRaises(RuntimeError):
                exec(process, env)
