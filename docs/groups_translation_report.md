# Groups translation and recommendation readiness

## Translation status

Nomad currently has no checked-in parallel translation dataset or fine-tuned
checkpoint. The required base checkpoint is `google-t5/t5-small`; it is not
silently replaced with mT5, NLLB, LibreTranslate, Google Translate, or a
hosted Hugging Face API. The new `services/t5_translation` service loads the
checkpoint once and rejects language pairs that have not been evaluated.

English/French (and the other default pairs in the service configuration) are
architecture-supported, not quality-certified. Arabic is intentionally
unsupported until a properly licensed English-Arabic corpus is selected,
fine-tuning is run, RTL rendering is checked, and a held-out metric such as
SacreBLEU plus manual review is recorded. No fine-tuning was claimed or
performed in this repository.

The Worker only forwards to the private service when both
`T5_INFERENCE_URL` and the secret `T5_INFERENCE_TOKEN` are configured. Flutter
never receives that service credential. Original text remains in storage and
the client caches only a separate translation projection.

## Guide recommendation dataset and algorithm

The local SQLite catalogue is the only available dataset in this workspace;
there is no external verified guide feed. Its quality is therefore dependent
on administrator-entered provenance. Unverified, inactive, suspended,
rejected, or provenance-less records are excluded.

The current deterministic scorer encodes destination, languages, interests,
specialties, accessibility needs, travel style, experience and free-text
tokens. It combines weighted categorical overlap with TF-IDF-style cosine
similarity. New guides use the same content score (no fabricated ratings), and
future feedback can be used for a separately versioned collaborative signal
once sufficient real interactions exist. Evaluation should use held-out
request/guide matches and report precision@k, recall@k and manual safety review.
