# Nomad private T5 translation service

This service uses the exact Apache-2.0 base checkpoint `google-t5/t5-small`.
It is self-hosted and has no Hugging Face hosted-inference dependency. Model
weights are cached by Transformers on the inference host and loaded once per
process. The original checkpoint is not a guarantee of quality for every pair;
only pairs listed in `T5_SUPPORTED_PAIRS` are accepted, and Arabic is not
enabled by default. Enable Arabic only after fine-tuning and held-out
evaluation with a properly licensed parallel corpus.

## Model files this service needs

Transformers (PyTorch) loads only these from a local checkpoint folder
(`T5_CHECKPOINT_PATH`), about 233 MB for t5-small:

- `config.json`, `generation_config.json`
- `model.safetensors` (weights)
- `spiece.model`, `tokenizer.json`, `tokenizer_config.json`

The Hugging Face repository also ships the same weights as `pytorch_model.bin`,
`tf_model.h5`, `flax_model.msgpack`, `rust_model.ot` and an `onnx/` folder
(about 1.9 GB together). The service never reads them. On the development
machine they were moved to `nomad_t5_models_unused_formats_backup_20261108`
(next to the project) on 2026-11-08. After the move, the trimmed folder was
load-tested offline with the service's own classes and translated correctly.
None of this is bundled in the Android app. Translation is online only and is
reached through the NOMAD server.

## Run locally

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
$env:T5_INFERENCE_TOKEN = 'replace-with-a-long-random-secret'
$env:T5_SUPPORTED_PAIRS = 'en-fr,fr-en'
uvicorn app:app --host 127.0.0.1 --port 8090
```

Set `T5_CHECKPOINT_PATH` to a separately fine-tuned local checkpoint. Do not
put the token or model files in Flutter. Configure the Worker with the same
token using `wrangler secret put T5_INFERENCE_TOKEN` and set
`T5_INFERENCE_URL` as a Worker variable. CPU inference is supported but may be
slow; model training and quality evaluation remain deployment-specific work.
