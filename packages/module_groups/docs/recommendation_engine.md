# Guides recommendation engine

## Dataset audit

The Groups package currently has no trusted guide dataset or backend catalogue. The previous three hard-coded names were unverified seed content, so they are no longer eligible for display or recommendation. `GroupsRepository.localGuides()` returns an empty list until a trusted import is available. The `Guide` model nevertheless defines the catalogue contract: destination, languages, interests/specialties, experience, qualifications, availability, ratings, travel style, accessibility information, description, verification and data provenance.

Only records with `verified == true` and a non-empty `dataSource` may be ranked. Missing ratings, qualifications, experience and availability remain missing; they are never inferred.

## Schema and feature encoding

Guide records should be stored in a module-owned catalogue table (or supplied by an existing trusted Nomad repository) with stable IDs, source/provenance, verification state, destination, normalized list fields, availability text, optional rating, optional years of experience, qualifications, travel styles and accessibility information. Lists are multi-valued categorical features. Free text is tokenized into lowercase alphanumeric terms.

## Scoring and filtering

`GuideRecommendationService.rank` applies deterministic content-based scoring:

```
score = .30 destination + .18 languages + .20 interests
      + .10 travel style + .10 accessibility + .07 TF-IDF/cosine
      + .05 evidence completeness
```

Each component is normalized to 0..1 by token overlap. TF-IDF uses the supplied local catalogue as its corpus; no network, model download or paid API is involved. Unverified records are filtered before scoring. A score is a ranking signal, not a rating or probability. `recommend` preserves the simple list API used by the UI.

## Cold start and feedback

New verified guides can be ranked from profile content alone; they do not need interaction history. Later, accepted guide requests, saves and explicit feedback can be stored as module-owned events and used for collaborative re-ranking once there is enough real data. No feedback is currently fabricated or collected by this implementation.

## Evaluation

Before enabling a remote catalogue, evaluate precision@k, recall@k and NDCG against a reviewed set of traveller preference/guide matches. Separately audit verification, missing-field rates, language and accessibility coverage, and ranking stability across repeated runs. Keep a deterministic baseline and compare any future collaborative model against it.

## Dependencies and cost

The current implementation uses only Dart and existing Flutter package dependencies. No Stripe, payment gateway, paid API, LLM API, scikit-learn, LightFM or ONNX Runtime is required. scikit-learn/LightFM could be assessed later in a self-hosted backend after interaction data exists; ONNX Runtime is unnecessary for this small deterministic catalogue and would add binary size and platform maintenance. OpenStreetMap/Overpass remains limited to attractions and is independent of guide ranking.
