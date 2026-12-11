# Agent Receipts: TypeSpec gaps and opportunities

Reviewed file: `docs/agent_receipts.typespec.tsp`
Checked against: `docs/agent_receipts.apispecs.md` and `docs/design-brief.md`
Scope: the HTTP API only. The CLI is out of scope for the TypeSpec.

## How to read this document

- Each item says what the gap is, why it matters, what to do, its priority and its disposition.
- Disposition follows one rule: High and Medium are `Address`. Low is `Defer`.
- `Done` marks an `Address` item that has been applied to the TypeSpec.
- Items only describe where the TypeSpec differs from the design. Nothing here asks for new design.

## Compile check

Command: `npx tsp compile docs/agent_receipts.typespec.tsp --no-emit`

Result: it compiled with no errors and no warnings.

```
TypeSpec compiler v1.19.0
- Compiling...
Compilation completed successfully.
```

No compile findings.

## Checks that came up clean

- Routes and methods match section 4.2 of the spec: `GET /health`, `GET /v1/claim-kinds`, `POST /v1/receipts`. HEAD on the two GET routes is backed by sections 5.1 and 5.2.
- Request fields, required and optional, and the nullable evidence fields match section 5.3.
- Request limits match: `summary` 1 to 20,000, evidence fields at most 2,000,000.
- Enums match: six claim kinds, three verdicts, `pass` and `fail`, nine error codes.
- Error status codes and their codes match section 4.7. The 401 response carries `WWW-Authenticate: Bearer`, and the 405 response carries `Allow`.
- Each operation lists the errors the spec gives for it. `/health` has no 401, as the spec says.
- Auth is modelled correctly: bearer or none on `/v1/*`, none on `/health`.
- Field names and types in `Receipt`, `Claim`, `VerdictCounts` and `ClaimKindInfo` match section 7.

---

## Gaps and opportunities

### 1. Error responses on `/v1/*` do not require `Cache-Control: no-store`

- **Description:** Section 4.5 says responses from `/v1/*` include `Cache-Control: no-store`. The success models require it. The shared `ErrorHeaders` model makes it optional (`cacheControl?`) for every error, so the `/v1/*` errors (400, 401, 405, 413, 415, 421, 422, 500) are weaker than the spec.
- **Why it matters:** A reader of the TypeSpec would think a client may see an error from `/v1/*` without the header. The spec says it is always sent. Cached error bodies are the risk the header is meant to remove.
- **Recommended action:** Keep the header optional only on the `/health` errors. Make it required on the errors used by the `/v1` operations, for example with two header models (one for `/health`, one for `/v1`).
- **Priority:** Medium
- **Disposition:** Done

### 2. Response string length limits are not set as constraints

- **Description:** Section 7.2 gives maximum lengths: `Claim.text` 1,000, `Claim.reason` 1,000, `Claim.subject` 500, `Claim.evidence` 500. The TypeSpec only mentions them in comments.
- **Why it matters:** The limits are part of the data shape in the spec. Generated schemas, clients and contract tests cannot see them.
- **Recommended action:** Add `@maxLength(1000)` to `text` and `reason`, and `@maxLength(500)` to `subject` and `evidence`.
- **Priority:** Medium
- **Disposition:** Done

### 3. `Receipt.id` format is not constrained

- **Description:** The spec fixes the id as `rcpt_` plus 32 lowercase hex characters (37 characters). The TypeSpec has a plain `string` and a comment.
- **Why it matters:** The format is exact and testable. A plain string lets any value pass in generated schemas and tests.
- **Recommended action:** Add `@pattern("^rcpt_[0-9a-f]{32}$")` to `id`.
- **Priority:** Medium
- **Disposition:** Done

### 4. Integer fields have no minimum of 0

- **Description:** The spec says `verdict_counts` values are whole numbers of 0 or more. `index` is a 0-based position and `ignored_sentences` is a count. All of these are plain `int32` with no `@minValue(0)`.
- **Why it matters:** The TypeSpec allows negative counts and indexes, which the design never produces.
- **Recommended action:** Add `@minValue(0)` to `VerdictCounts.verified`, `false`, `unproven`, `Claim.index` and `Receipt.ignored_sentences`.
- **Priority:** Medium
- **Disposition:** Done

### 5. The 200-claim limit is not set on `Receipt.claims`

- **Description:** Section 6.8 and 7 say a receipt holds at most 200 claims. The TypeSpec has `claims: Claim[]` with the limit only in a comment.
- **Why it matters:** This is a hard limit in the spec and the reason for a 422 error. The response schema should show it.
- **Recommended action:** Add `@maxItems(200)` to `claims`.
- **Priority:** Medium
- **Disposition:** Done

### 6. The "not only whitespace" rule for `summary` is not machine readable

- **Description:** The spec (sections 5.3 and 9.1, decision 4) rejects a summary with no non-whitespace character, with a 422. The TypeSpec only says so in comments. The field has `@minLength(1)` only, so a summary of `"   "` is valid by the schema.
- **Why it matters:** The schema and the real behaviour disagree for this input. Schema based validators and generated clients would accept a request the server rejects. The file's open question 5 admits this was left out on purpose.
- **Recommended action:** Add a `@pattern` that needs at least one non-whitespace character. Keep the comment about the 422 error. Pick the exact whitespace definition when you write the pattern, since the spec does not define it.
- **Priority:** Medium
- **Disposition:** Done

### 7. `created_at` type is looser than the spec format

- **Description:** The spec says UTC, ISO 8601 with seconds, ending in `Z` (for example `2026-12-11T09:30:00Z`, 20 characters). `utcDateTime` allows fractional seconds and offsets in generated schemas.
- **Why it matters:** A client could be built to accept formats the server never sends. This is minor because the comment gives the exact format.
- **Recommended action:** Either keep `utcDateTime` and note the exact format (already done), or use a `string` with a `@pattern` for `YYYY-MM-DDTHH:MM:SSZ`.
- **Priority:** Low
- **Disposition:** Defer

### 8. The claim kinds list size and item rules are not constrained

- **Description:** The spec says `claim_kinds` is always the six kinds in a fixed order, and each kind lists its evidence. The TypeSpec has plain arrays with comments. `checked_against` can be empty by the schema.
- **Why it matters:** The schema allows lists the server never returns. The order cannot be set in a schema anyway, so only the size can be improved.
- **Recommended action:** Add `@minItems(6) @maxItems(6)` to `claim_kinds` and `@minItems(1)` to `checked_against`.
- **Priority:** Low
- **Disposition:** Defer

### 9. The request `Content-Type` is a fixed literal, but the spec allows a charset

- **Description:** The spec allows `application/json; charset=utf-8`. The operation declares `@header contentType: "application/json"`, which is exactly one value. The comment says the charset is allowed, but the type says otherwise.
- **Why it matters:** The type and the comment disagree. Generated clients would never send the charset form that the spec accepts.
- **Recommended action:** Keep the literal for the body type and state in the doc that the charset parameter is also accepted (already done), or widen the type to a string. Choose one and make them agree.
- **Priority:** Low
- **Disposition:** Defer

### 10. HEAD operations reuse error models that carry a body

- **Description:** `headHealth` and `headClaimKinds` return the same error models as GET. Those models declare a JSON body. A HEAD response has no body. The 200 HEAD responses also do not show `Content-Type: application/json`, though the spec says all responses are JSON.
- **Why it matters:** The HEAD contract is unclear. The spec says HEAD is allowed but gives no HEAD error detail (the file's open question 6 notes this).
- **Recommended action:** Either add a note on each HEAD operation that error bodies are not sent for HEAD, or define header-only error variants for HEAD.
- **Priority:** Low
- **Disposition:** Defer

### 11. NUL and lone surrogate rule is not set as a constraint

- **Description:** Every string field must not contain NUL (U+0000) or a lone surrogate, or the server gives 422. The TypeSpec only says this in the `ReceiptRequest` comment.
- **Why it matters:** The schema accepts text the server rejects. Lone surrogates cannot be set in a schema pattern, but NUL can.
- **Recommended action:** Add a `@pattern` that excludes NUL to the four request strings, and keep the comment for the surrogate part. Only do this if the whitespace pattern in item 6 is also added, so the patterns can be joined.
- **Priority:** Low
- **Disposition:** Defer

### 12. Unused import and unused model

- **Description:** `@typespec/rest` is imported and `using Rest;` is set, but nothing from it is used. `NotFoundError` is defined but not attached to any operation (the comment explains why).
- **Why it matters:** Small clutter. A reader may look for REST decorators that do not exist. No compiler warning is raised.
- **Recommended action:** Remove the unused import and `using Rest;`. Keep `NotFoundError` only if it is wanted as documentation, or remove it.
- **Priority:** Low
- **Disposition:** Defer

---

## Summary table

| # | Gap or opportunity | Priority | Disposition |
| --- | --- | --- | --- |
| 1 | `Cache-Control: no-store` optional on `/v1/*` errors | Medium | Done |
| 2 | Response string length limits only in comments | Medium | Done |
| 3 | `Receipt.id` format not constrained | Medium | Done |
| 4 | Integer fields have no minimum of 0 | Medium | Done |
| 5 | 200-claim limit not set on `claims` | Medium | Done |
| 6 | Non-whitespace `summary` rule not machine readable | Medium | Done |
| 7 | `created_at` looser than the spec format | Low | Defer |
| 8 | Claim kinds list size and `checked_against` not constrained | Low | Defer |
| 9 | Request `Content-Type` literal vs charset allowed | Low | Defer |
| 10 | HEAD operations reuse error models with a body | Low | Defer |
| 11 | NUL and lone surrogate rule not set as a constraint | Low | Defer |
| 12 | Unused import and unused model | Low | Defer |

Totals: High 0, Medium 6, Low 6. Done 6, Defer 6.

## Questions for the owner

1. Should the TypeSpec describe the response limits (items 2 to 5) as constraints, even though no response model is planned to check them? The file's header says it only constrains what a planned model enforces. The spec lists them as part of the data shape.
2. What counts as whitespace for the `summary` rule (item 6)? The spec does not say.
3. Should HEAD error responses be treated as header-only (item 10)? The spec is silent.
