"""Private, self-hosted T5 translation service for Nomad.

The base checkpoint is intentionally fixed to google-t5/t5-small. A fine-tuned
checkpoint can be selected with T5_CHECKPOINT_PATH; the service refuses to
pretend unsupported language pairs are reliable.
"""
from functools import lru_cache
import os
import secrets
from typing import Optional

from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field
from transformers import AutoModelForSeq2SeqLM, AutoTokenizer

MODEL_ID = "google-t5/t5-small"
CHECKPOINT = os.getenv("T5_CHECKPOINT_PATH", MODEL_ID)
TOKEN = os.getenv("T5_INFERENCE_TOKEN", "").strip()
MAX_INPUT = int(os.getenv("T5_MAX_INPUT_LENGTH", "512"))
MAX_NEW = int(os.getenv("T5_MAX_NEW_TOKENS", "256"))
# The original checkpoint is only evaluated for these pairs. Add a pair only
# after a separately evaluated fine-tuned checkpoint is deployed.
SUPPORTED = {p.strip().lower() for p in os.getenv("T5_SUPPORTED_PAIRS", "en-fr,fr-en,en-de,de-en,en-ro,ro-en").split(",") if p.strip()}
LANGUAGE_NAMES = {"en": "English", "fr": "French", "de": "German", "ro": "Romanian", "ar": "Arabic"}

app = FastAPI(title="Nomad T5 translation", version="1")

class TranslationRequest(BaseModel):
    texts: list[str] = Field(min_length=1, max_length=20)
    target: str = Field(min_length=2, max_length=32)
    source: Optional[str] = Field(default=None, max_length=32)

@lru_cache(maxsize=1)
def model_pair():
    tokenizer = AutoTokenizer.from_pretrained(CHECKPOINT)
    model = AutoModelForSeq2SeqLM.from_pretrained(CHECKPOINT)
    model.eval()
    return tokenizer, model

def auth(value: Optional[str]) -> None:
    if not TOKEN or not value or not secrets.compare_digest(value.removeprefix("Bearer "), TOKEN):
        raise HTTPException(status_code=401, detail="invalid service authentication")

@app.get("/health")
def health():
    return {"ok": True, "model": MODEL_ID, "checkpoint": CHECKPOINT, "loaded": model_pair.cache_info().currsize == 1}

@app.get("/ready")
def ready():
    try:
        model_pair()
    except Exception as exc:
        raise HTTPException(status_code=503, detail="model_not_ready") from exc
    return {"ready": True, "model": MODEL_ID, "checkpoint": CHECKPOINT}

@app.post("/v1/translate")
def translate(request: TranslationRequest, authorization: Optional[str] = Header(default=None)):
    auth(authorization)
    cleaned = [item.strip() for item in request.texts]
    if any(len(item) > 3000 for item in cleaned):
        raise HTTPException(status_code=413, detail="text is too long")
    if not any(cleaned):
        return {"translations": ["" for _ in cleaned], "source": request.source}
    source = (request.source or "en").lower().split("-")[0]
    target = request.target.lower().split("-")[0]
    if source == target:
        return {"translations": cleaned, "source": source}
    if f"{source}-{target}" not in SUPPORTED:
        raise HTTPException(status_code=422, detail="language pair has not been evaluated")
    tokenizer, model = model_pair()
    prompts = [f"translate {LANGUAGE_NAMES[source]} to {LANGUAGE_NAMES[target]}: {item}" if item else "" for item in cleaned]
    encoded = tokenizer(prompts, return_tensors="pt", padding=True, truncation=True, max_length=MAX_INPUT)
    output = model.generate(**encoded, max_new_tokens=MAX_NEW)
    translated = tokenizer.batch_decode(output, skip_special_tokens=True)
    return {"translations": translated, "source": source}
