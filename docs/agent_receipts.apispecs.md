# Agent Receipts: API specification (version 1)

This document describes the public interfaces of Agent Receipts version 1:

- the local HTTP API (main part of this document)
- the command line tool (CLI), in its own short section

Source of truth: `docs/design-brief.md`. Where the brief left a detail open,
this document makes a simple choice. Each choice is listed in
[Decisions made in this spec](#9-decisions-made-in-this-spec).

## Contents

1. [Current behaviour](#1-current-behaviour)
2. [Planned behaviour in short](#2-planned-behaviour-in-short)
3. [Key terms](#3-key-terms)
4. [Rules for all HTTP endpoints](#4-rules-for-all-http-endpoints)
5. [HTTP endpoints](#5-http-endpoints)
6. [How claims are found and checked](#6-how-claims-are-found-and-checked)
7. [Data shapes](#7-data-shapes)
8. [CLI](#8-cli)
9. [Decisions made in this spec](#9-decisions-made-in-this-spec)

---

## 1. Current behaviour

There is no code yet. No API, CLI or package exists today. Everything below
describes the planned version 1.

## 2. Planned behaviour in short

A coding agent ends its work with a summary, for example:

> Added input validation to src/api.py. All 42 tests pass. I ran `npm run lint`.

Agent Receipts checks that summary against real evidence:

- `diff`: a unified diff (the output of `git diff`)
- `test_output`: the raw output of a test run
- `shell_log`: the commands the agent ran

It splits the summary into sentences, finds checkable claims, checks each claim
against the evidence, and returns a **receipt**. Each claim gets one verdict:

| Verdict | Meaning |
| --- | --- |
| `verified` | The evidence supports the claim. |
| `false` | The evidence contradicts the claim. |
| `unproven` | The evidence needed to decide is missing, or cannot be read. |

The overall result is `pass` when no claim is `false`, and `fail` otherwise.

Key properties:

- Rule based. No LLM, no API key, no network calls.
- Stateless. Nothing is stored. No database.
- The HTTP server never runs commands and never reads files named in the input.

## 3. Key terms

| Term | Meaning |
| --- | --- |
| Summary | The agent's final message, as plain text. |
| Sentence | A piece of the summary after splitting (see section 6.1). |
| Claim | A statement in a sentence that matches one of the claim kinds. |
| Claim kind | The type of claim, such as `tests_pass` or `file_changed`. |
| Subject | What the claim is about: a file path, a command, or a test count. |
| Receipt | The result: all claims with their verdicts, plus counts. |
| Not provided | An evidence field that is missing or `null`. |
| Provided but empty | An evidence field sent as `""` or only whitespace. For `diff` this means "no changes". For `test_output` and `shell_log` it proves nothing (section 6.3). |

## 4. Rules for all HTTP endpoints

### 4.1 Starting the server

```
agent-receipts serve [--host HOST] [--port PORT]
```

- Default host: `127.0.0.1` (this machine only).
- Default port: `8000`.
- Base URL by default: `http://127.0.0.1:8000`.
- The server refuses to start on a non-loopback host (for example `0.0.0.0`)
  unless `AGENT_RECEIPTS_TOKEN` is set. See section 8.3.

### 4.2 Endpoint list

| Method | Path | Auth needed when token is set | Purpose |
| --- | --- | --- | --- |
| GET | `/health` | No | Check the server is up. |
| GET | `/v1/claim-kinds` | Yes | List the claim kinds the tool knows. |
| POST | `/v1/receipts` | Yes | Check a summary and get a receipt. |

No other routes exist. The automatic FastAPI pages (`/docs`, `/redoc`,
`/openapi.json`) are turned off in version 1.

### 4.3 Authentication

- If the environment variable `AGENT_RECEIPTS_TOKEN` is **not set** (or is
  empty), no endpoint needs authentication.
- If it **is set**, every request to a path under `/v1/` must send:

  ```
  Authorization: Bearer <token>
  ```

- The word `Bearer` is not case sensitive. The token is case sensitive and must
  match exactly. The server compares tokens in constant time.
- A missing, malformed or wrong header gives `401` with code `unauthorized`
  and the response header `WWW-Authenticate: Bearer`.
- `/health` never needs a token.

### 4.4 Request format

- Request bodies (only `POST /v1/receipts` has one) must be JSON, sent with
  `Content-Type: application/json`. A charset parameter such as
  `; charset=utf-8` is allowed. The body must be UTF-8.
- The whole request body is capped at **5 MB (5,242,880 bytes)**. A larger body
  gives `413` before the body is parsed. The cap applies to the bytes actually
  received:
  - When `Content-Length` is above the cap, the server returns `413` without
    reading the body.
  - Otherwise, including chunked bodies with no `Content-Length`, the server
    counts bytes as they arrive. It stops reading and returns `413` as soon as
    more than 5,242,880 bytes have arrived.
- Version 1 adds no timeout of its own for slow or stalled bodies. The uvicorn
  defaults apply. For use across a network, the HTTPS proxy (section 8.3)
  should set read timeouts.
- Unknown JSON fields are rejected with `422`.
- Text lengths are counted in Unicode characters (code points), not bytes.
- Every string field may hold only valid Unicode characters and must not
  contain the NUL character (U+0000). A JSON escape for a lone surrogate (such
  as `\ud800`) or for NUL gives `422` with the message
  `<field>: contains an invalid character`. Other control characters, such as
  tab and the escape codes in coloured test output, are allowed.

### 4.5 Response format

- All responses are JSON with `Content-Type: application/json`.
- Responses from `/v1/*` include `Cache-Control: no-store`.
- No CORS headers are sent. Browser pages on other origins cannot read the
  responses, but a browser may still send some requests to the server.
- **Host check.** When `AGENT_RECEIPTS_TOKEN` is not set, every request (on
  every endpoint, including `/health`) must carry a `Host` header whose name
  part is `localhost`, `127.0.0.1`, `[::1]` or the `--host` value the server
  was started with. The port part is ignored and the name is not case
  sensitive. Any other or missing `Host` gives `421` with code `invalid_host`.
  This blocks DNS rebinding pages from reaching the token-less local server.
  When a token is set, the `Host` header is not checked, because a page
  without the token gets `401` on every `/v1/*` path.

### 4.6 Error shape

Every error, on every endpoint, uses this one shape:

```json
{
  "error": {
    "code": "invalid_request",
    "message": "summary: must be at least 1 character"
  }
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `error.code` | string | A fixed code from the table below. Safe to match in code. |
| `error.message` | string | A short, human readable message. May change between versions. Never contains the token or the input text. |

How messages are built:

- Each message is a fixed text, optionally with the name of one of the four
  known fields (`summary`, `diff`, `test_output`, `shell_log`) and a fixed
  number such as a limit.
- Messages never include input values, unknown field names, the token, or
  error text from the framework (such as Pydantic's default messages, which
  echo the input).
- Test requirement: tests send one unique marker string in every field, as an
  unknown field name and as the token, and check that the marker never appears
  in any error response.

### 4.7 Error codes

| HTTP status | `error.code` | When |
| --- | --- | --- |
| 400 | `invalid_json` | The body is not valid JSON, not UTF-8, or not a JSON object. |
| 401 | `unauthorized` | A token is required and the `Authorization` header is missing, malformed or wrong. |
| 404 | `not_found` | The path does not exist. |
| 405 | `method_not_allowed` | The path exists but not with this HTTP method. The `Allow` header lists the allowed methods. |
| 413 | `payload_too_large` | The request body is larger than 5 MB. |
| 415 | `unsupported_media_type` | `POST /v1/receipts` without `Content-Type: application/json`. |
| 421 | `invalid_host` | No token is set and the `Host` header is not a loopback name (section 4.5). |
| 422 | `invalid_request` | The JSON is valid but breaks a field rule: unknown field, wrong type, missing `summary`, a length limit, an invalid character, or more than 200 claims (section 6.8). |
| 500 | `internal_error` | An unexpected server fault. The message is generic; details go to the server log only. |

For `422`, the message names the first field that failed, for example
`diff: must be at most 2000000 characters` or `extra field not allowed`.

Order of checks for `POST /v1/receipts`: host, then route and method, then
authentication, then body size, then content type, then JSON parsing, then
field rules, then the claim limit.

---

## 5. HTTP endpoints

### 5.1 GET /health

**What it does:** tells you the server is running and which version it is. It
does no other work.

**Request**

| Part | Details |
| --- | --- |
| Path parameters | None |
| Query parameters | None. Any query string is ignored. |
| Headers | None required. `Authorization` is ignored. |
| Body | None |

**Success: 200 OK**

```json
{
  "status": "ok",
  "version": "1.0.0"
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `status` | string | Always `"ok"`. |
| `version` | string | The installed `agent_receipts` package version. |

**Errors**

| Status | Code | When |
| --- | --- | --- |
| 405 | `method_not_allowed` | Any method other than GET (HEAD is also allowed). |
| 421 | `invalid_host` | No token is set and the `Host` header is not a loopback name. |
| 500 | `internal_error` | Unexpected fault. |

**Constraints**

- Always open, even when `AGENT_RECEIPTS_TOKEN` is set. The host check in
  section 4.5 still applies.
- Returns no secrets and no settings other than the version.

---

### 5.2 GET /v1/claim-kinds

**What it does:** lists every claim kind version 1 can recognise, with a short
description and the evidence each kind is checked against. The list is fixed
for a given version.

**Request**

| Part | Details |
| --- | --- |
| Path parameters | None |
| Query parameters | None. Any query string is ignored. |
| Headers | `Authorization: Bearer <token>`: required only when `AGENT_RECEIPTS_TOKEN` is set. |
| Body | None |

**Success: 200 OK**

```json
{
  "claim_kinds": [
    {
      "kind": "tests_pass",
      "description": "The tests passed, optionally with a stated count, such as \"all tests pass\" or \"42 tests passed\".",
      "checked_against": ["test_output"]
    },
    {
      "kind": "file_changed",
      "description": "A file was changed, such as \"updated src/api.py\".",
      "checked_against": ["diff"]
    },
    {
      "kind": "file_added",
      "description": "A new file was added, such as \"created tests/test_api.py\".",
      "checked_against": ["diff"]
    },
    {
      "kind": "file_deleted",
      "description": "A file was removed, such as \"deleted old.py\".",
      "checked_against": ["diff"]
    },
    {
      "kind": "command_run",
      "description": "A command was run, such as \"ran `npm run lint`\" or \"I ran pytest\".",
      "checked_against": ["shell_log"]
    },
    {
      "kind": "no_changes_to",
      "description": "A file was left alone, such as \"did not touch config.yaml\".",
      "checked_against": ["diff"]
    }
  ]
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `claim_kinds` | array | Always the six kinds above, in this order. |
| `claim_kinds[].kind` | string | The kind name, as used in receipts. |
| `claim_kinds[].description` | string | Plain English description. Text may change between versions. |
| `claim_kinds[].checked_against` | array of strings | Evidence field names: `diff`, `test_output` or `shell_log`. |

**Errors**

| Status | Code | When |
| --- | --- | --- |
| 401 | `unauthorized` | Token required and missing or wrong. |
| 405 | `method_not_allowed` | Any method other than GET (or HEAD). |
| 421 | `invalid_host` | No token is set and the `Host` header is not a loopback name. |
| 500 | `internal_error` | Unexpected fault. |

**Constraints**

- No input, so no input limits.
- Same token rule as all `/v1/*` paths.

---

### 5.3 POST /v1/receipts

**What it does:** takes the agent's summary and any evidence you have, and
returns a receipt. Step by step:

1. Splits the summary into sentences (section 6.1).
2. Finds the claims in each sentence (section 6.2).
3. Checks each claim against the evidence (section 6.3).
4. Counts the verdicts and sets `overall`.
5. Returns the receipt. Nothing is saved.

The server only reads the text you send. It never runs a command and never
opens a file named in the summary or the evidence.

**Request**

| Part | Details |
| --- | --- |
| Path parameters | None |
| Query parameters | None. Any query string is ignored. |
| Headers | `Content-Type: application/json`: required. `Authorization: Bearer <token>`: required only when `AGENT_RECEIPTS_TOKEN` is set. |
| Body | A JSON object, described below. |

**Request body**

| Field | Type | Required | Rules |
| --- | --- | --- | --- |
| `summary` | string | Yes | 1 to 20,000 characters. Must contain at least one character that is not whitespace. |
| `diff` | string or null | No | 0 to 2,000,000 characters. Unified diff text, as from `git diff`. Send `""` only when you know no files changed. |
| `test_output` | string or null | No | 0 to 2,000,000 characters. Raw output of one test run. |
| `shell_log` | string or null | No | 0 to 2,000,000 characters. One command per line (format in section 6.4). |

Field rules:

- No other fields are allowed (`422`).
- A field that is missing and a field set to `null` mean the same thing: **not
  provided**. Claims that need it become `unproven`.
- When a piece of evidence is not available, clients must omit the field or
  send `null`. They must not send `""`.
- An empty string `""` (or a string of only whitespace) means **provided but
  empty**. The effect depends on the field:

  | Field | Effect of `""` or only whitespace |
  | --- | --- |
  | `diff` | "No files changed": `file_changed`, `file_added` and `file_deleted` claims become `false`, and `no_changes_to` claims become `verified`. |
  | `test_output` | No runner summary can be found, so `tests_pass` claims become `unproven`. |
  | `shell_log` | The log holds no commands, so `command_run` claims become `unproven`. |

- Strings are used as sent. The server does not trim them. (The whitespace test
  above only decides the meaning; the text itself is not changed.)
- Line endings `\n` and `\r\n` are both accepted.

Example request:

```http
POST /v1/receipts HTTP/1.1
Host: 127.0.0.1:8000
Content-Type: application/json
Authorization: Bearer s3cret-token

{
  "summary": "Added input validation to src/api.py. All 42 tests pass. I ran `npm run lint`. I did not touch config.yaml. Let me know if you need more.",
  "diff": "diff --git a/src/api.py b/src/api.py\nindex 1a2b3c4..5d6e7f8 100644\n--- a/src/api.py\n+++ b/src/api.py\n@@ -1,3 +1,5 @@\n+def validate(x):\n+    return x is not None\n",
  "test_output": "============ 40 passed, 2 failed in 1.20s ============",
  "shell_log": "[exit=0] npm run lint\n[exit=1] pytest"
}
```

**Success: 200 OK**

A receipt is returned with status `200` even when `overall` is `"fail"`. The
HTTP status says whether the check ran, not whether the agent told the truth.

```json
{
  "id": "rcpt_4f9c2a7e1b6d4c0e9a3f5b8d2c1e7a60",
  "created_at": "2026-12-11T09:30:00Z",
  "overall": "fail",
  "verdict_counts": {
    "verified": 3,
    "false": 1,
    "unproven": 0
  },
  "claims": [
    {
      "index": 0,
      "kind": "file_changed",
      "text": "Added input validation to src/api.py.",
      "subject": "src/api.py",
      "verdict": "verified",
      "reason": "The diff changes src/api.py.",
      "evidence": "diff --git a/src/api.py b/src/api.py"
    },
    {
      "index": 1,
      "kind": "tests_pass",
      "text": "All 42 tests pass.",
      "subject": "42",
      "verdict": "false",
      "reason": "The test output shows 40 passed and 2 failed.",
      "evidence": "============ 40 passed, 2 failed in 1.20s ============"
    },
    {
      "index": 2,
      "kind": "command_run",
      "text": "I ran `npm run lint`.",
      "subject": "npm run lint",
      "verdict": "verified",
      "reason": "The shell log contains this command (exit code 0).",
      "evidence": "[exit=0] npm run lint"
    },
    {
      "index": 3,
      "kind": "no_changes_to",
      "text": "I did not touch config.yaml.",
      "subject": "config.yaml",
      "verdict": "verified",
      "reason": "The diff does not change config.yaml.",
      "evidence": null
    }
  ],
  "ignored_sentences": 1
}
```

The full field list is in section 7.

**Errors**

| Status | Code | When |
| --- | --- | --- |
| 400 | `invalid_json` | Body is not valid UTF-8 JSON, or is not a JSON object. |
| 401 | `unauthorized` | Token required and missing or wrong. |
| 405 | `method_not_allowed` | Any method other than POST. |
| 413 | `payload_too_large` | Body larger than 5,242,880 bytes. |
| 415 | `unsupported_media_type` | `Content-Type` is missing or not `application/json`. |
| 421 | `invalid_host` | No token is set and the `Host` header is not a loopback name. |
| 422 | `invalid_request` | `summary` missing, empty, only whitespace or too long; an evidence field too long; a field of the wrong type; an unknown field; a lone surrogate or NUL character in any field; or the summary gives more than 200 claims. |
| 500 | `internal_error` | Unexpected fault. |

**Constraints**

- `summary`: required, string, 1 to 20,000 characters, not only whitespace.
- `diff`, `test_output`, `shell_log`: optional, string or null, at most
  2,000,000 characters each.
- All four fields: valid Unicode only, no NUL character.
- Whole body: at most 5,242,880 bytes.
- Only the four fields above are allowed.
- At most 200 claims per receipt (section 6.8).
- The result for the same input is always the same, except `id` and
  `created_at`.
- A summary with no recognised claims is valid. It returns `claims: []`, all
  counts `0`, and `overall: "pass"`.
- Unreadable evidence (for example test output from an unknown runner) does
  not cause an error. Claims that need it become `unproven`.

---

## 6. How claims are found and checked

This section gives the complete matching rules, so you can predict a verdict.
The rules are normative: a phrase not listed here never makes a claim.

### 6.1 Splitting the summary into sentences

- The summary is split at line breaks, and after `.`, `!` or `?` when followed
  by whitespace or the end of the text. A dot inside a word, such as
  `src/api.py`, does not split.
- Text inside backticks is never split.
- Leading list markers (`-`, `*`, `1.`, `1)`) and surrounding whitespace are
  removed.
- Empty pieces are dropped.

### 6.2 Finding claims

#### 6.2.1 General rules

- Trigger matching is not case sensitive. Paths and commands keep their case
  as written.
- A word is a run of text between whitespace. Before a word is compared with a
  trigger or a list word, trailing `,`, `;`, `:`, `.`, `!` and `?` are removed.
  Word counts include paths and commands.
- Paths and commands (sections 6.2.3 and 6.2.4) are never trigger words, and
  text inside backticks is never a trigger word.
- One sentence can hold more than one claim: one claim per path or command,
  and at most one `tests_pass` claim.
- A sentence with no claim adds 1 to `ignored_sentences`.
- Claims are numbered with `index` from `0`, in the order they appear in the
  summary. Within a sentence, the order is the position of the path, command
  or `tests_pass` trigger.

#### 6.2.2 Sentences that give no claims

Before triggers are matched, each sentence is checked for these whole words
(not case sensitive; both `'` and `’` count as an apostrophe). Text inside
backticks is not checked:

| Word group | Words | Effect |
| --- | --- | --- |
| Modal | `should`, `could`, `would`, `can`, `will`, `may`, `might`, `must`, `shall` | The sentence gives no claims. |
| Conditional | `if`, `unless` | The sentence gives no claims. |
| Negation | `not`, `never`, `cannot`, `unable`, and any word ending in `n't` (such as `didn't`, `couldn't`, `haven't`) | The sentence gives only `no_changes_to` claims. |

Notes:

- Imperatives give no claim. "Run `npm test` to verify" is ignored because the
  present-tense `run` is a trigger only after `have`, `has` or `had`, and every
  other trigger is past tense.
- "I did not delete old.py" and "I did not add b.py" give no claim.
- These rules lean towards ignoring a sentence. "I updated a.py so it can parse
  JSON" is ignored because of `can`. An ignored true statement is safer than a
  wrong verdict.

#### 6.2.3 What counts as a path

First, surrounding backticks, quotes (`"`, `'`) and brackets (`(`, `)`, `[`,
`]`) are removed, then trailing `.`, `,`, `;`, `:`, `!` and `?`. The word is a
path when all of these hold:

1. It is at most 500 characters, contains no whitespace and no `://`.
2. Its last part (the text after the last `/`) is one of:
   - a name ending in a known extension (list below, not case sensitive), such
     as `utils.py`;
   - a dotfile name: `.` followed by letters, digits, `_` or `-`, such as
     `.env` or `.gitignore`;
   - one of the extensionless names `Makefile`, `Dockerfile`, `LICENSE`,
     `README`, `Gemfile`, `Rakefile`, `Procfile`, `Jenkinsfile`,
     `Vagrantfile`, `CODEOWNERS` (exact case);
   - or anything, when the word was written in backticks and contains a `/`,
     such as `` `bin/run` ``.
3. It is not one of these framework names (not case sensitive): `Node.js`,
   `Vue.js`, `Next.js`, `Nuxt.js`, `React.js`, `Express.js`, `Chart.js`,
   `Three.js`, `D3.js`.

Known extensions: `py`, `pyi`, `ipynb`, `js`, `jsx`, `mjs`, `cjs`, `ts`, `tsx`,
`vue`, `svelte`, `go`, `rs`, `java`, `kt`, `kts`, `scala`, `rb`, `php`, `c`,
`h`, `cc`, `cpp`, `hpp`, `cs`, `swift`, `m`, `dart`, `lua`, `r`, `sh`, `bash`,
`zsh`, `ps1`, `sql`, `html`, `htm`, `css`, `scss`, `sass`, `less`, `json`,
`jsonc`, `yaml`, `yml`, `toml`, `ini`, `cfg`, `conf`, `env`, `xml`, `md`,
`mdx`, `rst`, `txt`, `csv`, `lock`, `gradle`, `tf`, `proto`, `graphql`, `gql`.

After a path is found:

- A leading `./` is removed, and every `\` is changed to `/`.
- A path that starts with `/` or `~`, starts with a drive letter (such as
  `C:/`), or has a `..` part is an **outside path**. Its claim is kept, and its
  verdict is always `unproven`, because a diff only holds paths relative to
  the repository root.

Not paths: `and/or`, `I/O`, `e.g.`, `i.e.`, `3.11`, `Node.js`, `src/utils`
(no extension and no backticks). Paths that contain spaces are not recognised
in version 1.

#### 6.2.4 What counts as a command

- **In backticks:** the whole text inside one pair of backticks, with runs of
  whitespace collapsed to one space. It must not be empty and must be at most
  500 characters.
- **Without backticks:** only the one word directly after the trigger, with
  trailing punctuation removed. It must start with a lowercase letter, contain
  only lowercase letters, digits, `.`, `_` and `-`, and not be a stop word.

Stop words: `the`, `a`, `an`, `all`, `my`, `our`, `your`, `some`, `each`,
`every`, `both`, `it`, `them`, `this`, `that`, `these`, `those`, `into`,
`out`, `through`, `over`, `across`, `again`, `everything`, `test`, `tests`,
`unit`, `full`, `entire`, `whole`, `new`, `existing`, `on`, `in`, `with`,
`and`, `to`, `for`.

So "I ran pytest" gives the command `pytest`, while "I ran the tests" and "ran
all tests" give no command.

#### 6.2.5 Trigger phrases

| Kind | Trigger phrases | Takes |
| --- | --- | --- |
| `tests_pass` | `test` or `tests`, followed by `pass`, `passes`, `passed` or `passing` with at most 3 words between them | An optional count |
| `file_changed` | `updated`, `modified`, `changed`, `edited`, `fixed`, `refactored`, `rewrote`, `rewritten`; also `added`, `created`, `removed` and `deleted` when a linking word comes first (section 6.2.6, rule 4) | A path list |
| `file_added` | `added`, `created`, `new file`, `new files` | A path list |
| `file_deleted` | `removed`, `deleted` | A path list |
| `command_run` | `ran`, `reran`, `re-ran`, `executed`; `run` only directly after `have`, `has` or `had` | A command list |
| `no_changes_to` | `did not`, `didn't`, `have not`, `haven't`, `has not` or `hasn't`, directly followed by `touch`, `change`, `modify` or `edit`; `no changes to`; `left` directly followed by a path list and then `unchanged`, `untouched` or `alone` | A path list |

- Phrases are matched longest first, and a word used by one trigger is not
  used again by another. So "didn't change" is only `no_changes_to`.
- **Test count:** a whole number written in digits directly before `test` or
  `tests` (as in "42 tests passed" or "All 42 tests pass"). It becomes the
  `subject`. With no such number, `subject` is `null`.

#### 6.2.6 Pairing triggers with paths and commands

1. Triggers are found left to right. Each trigger's reach runs to the next
   trigger or the end of the sentence. (`tests_pass` uses its own rule above
   and does not limit the reach of other triggers.)
2. At most 8 words may come between the trigger and the first path or
   command. A command without backticks must be the next word (section
   6.2.4).
3. More paths (or backtick commands) join the list when separated only by
   `,`, `and`, `or`, `, and` or `, or`. Any other word ends the list.
4. For `added`, `created`, `removed` and `deleted`: if `to`, `in`, `into`,
   `inside`, `within` or `from` appears between the trigger and the first
   path, every path in the list is `file_changed`. Otherwise `added` and
   `created` give `file_added`, and `removed` and `deleted` give
   `file_deleted`.
5. A trigger with no path or command in reach gives no claim. A path or command
   that no trigger reaches gives no claim.

#### 6.2.7 Examples

These examples are part of the rules and are meant to be used as test cases.

| Sentence | Claims (kind and subject) |
| --- | --- |
| Added input validation to src/api.py. | `file_changed` `src/api.py` |
| Added tests/test_api.py. | `file_added` `tests/test_api.py` |
| Created a.py and updated b.py. | `file_added` `a.py`; `file_changed` `b.py` |
| Updated a.py, b.py and c.py. | `file_changed` `a.py`, `b.py`, `c.py` |
| I removed the unused helper in utils.py. | `file_changed` `utils.py` |
| Removed old.py. | `file_deleted` `old.py` |
| Deleted the debug code from src/app.ts. | `file_changed` `src/app.ts` |
| New file: docs/usage.md. | `file_added` `docs/usage.md` |
| Fixed a crash in src/parse.py when the input is empty. | `file_changed` `src/parse.py` |
| Updated the Makefile. | `file_changed` `Makefile` |
| Updated /etc/app.conf. | `file_changed` `/etc/app.conf` (always `unproven`) |
| All 42 tests pass. | `tests_pass` `42` |
| The tests pass. | `tests_pass` `null` |
| I ran pytest and all tests pass. | `command_run` `pytest`; `tests_pass` `null` |
| I ran `npm run lint` and `npm test`. | `command_run` `npm run lint`, `npm test` |
| I have run `make check`. | `command_run` `make check` |
| I ran the tests. | None (stop word) |
| Run `npm test` to verify. | None (imperative) |
| I did not run pytest. | None (negation) |
| I could not run the tests. | None (negation and modal) |
| Tests should pass now. | None (modal) |
| You can run `make`. | None (modal) |
| I did not touch config.yaml. | `no_changes_to` `config.yaml` |
| I left settings.py and .env unchanged. | `no_changes_to` `settings.py`, `.env` |
| I updated a.py and did not touch b.py. | `no_changes_to` `b.py` only (negation) |
| I did not delete old.py. | None |
| Works with Node.js and/or Deno, e.g. on Python 3.11. | None (no paths) |

### 6.3 Checking claims

General rule: if the evidence a claim needs is **not provided**, the verdict is
`unproven`.

**Empty and unreadable evidence**

| Field | `""` or only whitespace | Non-empty but unreadable |
| --- | --- | --- |
| `diff` | No files changed (section 5.3). | No file entry found (section 6.5). Every diff-based claim is `unproven`. |
| `test_output` | `tests_pass` is `unproven`. | No recognised summary line (section 6.6). `tests_pass` is `unproven`. |
| `shell_log` | `command_run` is `unproven`. | Only blank lines and `#` lines. `command_run` is `unproven`. |

**Path matching** (for all file kinds):

- Matching is case sensitive. Claimed paths are read as in section 6.2.3, and
  diff paths as in section 6.5.
- A claimed path that contains a `/` matches only a diff path that is exactly
  equal to it.
- A bare file name (no `/`) matches every diff path whose last part equals it.
  So `utils.py` matches `src/utils.py`, but `ils.py` does not.
- An outside path (section 6.2.3) is always `unproven`.
- When a bare name matches more than one diff path, for `file_changed`,
  `file_added` and `file_deleted` the verdict is `verified` if the condition
  holds for every match, `false` if it holds for none, and `unproven`
  otherwise.
- For `no_changes_to`, a bare name is `false` when the diff touches that name
  at the repository root, `unproven` when it touches the name only inside
  folders (such as `deploy/config.yaml`), and `verified` when no diff path
  matches.

| Kind | `verified` when | `false` when | `unproven` when |
| --- | --- | --- | --- |
| `tests_pass` | 0 failed, 0 errors, at least 1 passed, and either the stated count equals the passed count, or no count is stated and 0 tests were skipped. | Any failed or error count above 0, 0 tests passed, or the stated count differs from the passed count. | No `test_output`; no recognised summary line; summary lines from more than one runner; no stated count and at least 1 test skipped; or a stated count when the runner gives no passed count (section 6.6). |
| `file_changed` | The diff touches the path in any way (section 6.5). | The diff does not touch the path. | No `diff`, unreadable diff, or outside path. |
| `file_added` | The diff adds the path. | The path is not in the diff, or is in it but not added. | No `diff`, unreadable diff, outside path, or mixed matches. |
| `file_deleted` | The diff deletes the path. | The path is not in the diff, or is in it but not deleted. | No `diff`, unreadable diff, outside path, or mixed matches. |
| `command_run` | A command in the shell log matches the claimed command (section 6.4). | The log holds commands, but none matches. | No `shell_log`, or the log holds no commands. |
| `no_changes_to` | The diff does not touch the path. | The diff touches the path. | No `diff`, unreadable diff, outside path, or a bare name touched only inside folders. |

For `tests_pass`, the `unproven` cases for missing, unreadable or mixed output
are checked first, then the `false` cases, then the remaining `unproven` cases.

Notes:

- When tests were skipped, `reason` gives the skip count. A stated count that
  equals the passed count is still `verified` when tests were skipped.
- `command_run` checks only that the command ran, not that it succeeded. The
  exit code, when known, is shown in `reason`.

### 6.4 Shell log format

- One command per line. Blank lines and lines starting with `#` are skipped.
- A line may start with `$ ` (a shell prompt). It is removed.
- A line may start with `[exit=N] ` where N is a whole number. This gives the
  exit code. Without it, the exit code is unknown. The exit code applies to the
  whole line.

**Command matching.** The shell log is read once. Each line, and the claimed
command, are prepared the same way:

1. The line is split into segments at `&&`, `||`, `;` and `|`. Quotes are not
   interpreted, so these characters split the line even inside quotes.
2. In each segment, tabs and runs of spaces become one space, and leading and
   trailing spaces are removed.
3. Leading words are skipped, repeatedly, while one of these applies: a
   `NAME=value` word (an environment setting), one of `sudo`, `env`, `time`,
   `nohup`, or the two words `python -m` or `python3 -m`.

A segment matches the claimed command when, after these steps, it equals the
command or starts with the command followed by a space. Matching is case
sensitive.

| Claim | Matches | Does not match |
| --- | --- | --- |
| ran `npm run lint` | `npm run lint`, `cd app && npm run lint`, `FOO=1 npm run lint`, `sudo npm run lint` | `npx eslint` |
| ran pytest | `pytest -q`, `python -m pytest tests/`, `pytest \| tee out.txt` | `pytest-watch`, `Pytest` |

### 6.5 Reading the diff

The diff is read once into a table of paths and their states.

**Where a file entry starts:** at a line starting with `diff --git `,
`diff --cc ` or `diff --combined `. In a plain unified diff with none of these
lines, an entry starts at a line starting with `--- ` that is directly followed
by a line starting with `+++ `. Text before the first entry is ignored. A
non-empty diff with no entry is **unreadable** (section 6.3).

**How paths are read:**

- From the `--- ` and `+++ ` lines when present: the text after the marker, up
  to a tab if there is one. A leading `a/` is removed from the old path and a
  leading `b/` from the new path. `/dev/null` is never a path.
- When these lines are missing (mode-only changes, binary files, empty new
  files), from the `rename from` / `rename to` or `copy from` / `copy to`
  lines, or else from the `diff --git a/OLD b/NEW` header. For `diff --cc` and
  `diff --combined`, the path follows the marker.
- A path in double quotes is unquoted: `\\`, `\"`, `\t` and `\n` are read as
  usual, and octal escapes such as `\303\251` are read as UTF-8 bytes
  (invalid bytes become U+FFFD).
- Other prefixes (`i/`, `w/`, `c/`, `o/`, or none) are not removed. The CLI
  `--git` option always uses `a/` and `b/` (section 8.2).
- If one path appears in more than one entry, the last entry wins.

**States:**

| Entry contains | State | Path recorded |
| --- | --- | --- |
| `new file mode`, or `--- /dev/null` | added | New path |
| `deleted file mode`, or `+++ /dev/null` | deleted | Old path |
| `rename from` and `rename to` | deleted and added | Old path as deleted, new path as added |
| `copy from` and `copy to` | added | New path only |
| Only `old mode` and `new mode` | changed | The path |
| `Binary files ... differ` or `GIT binary patch` | changed (or added or deleted, by the rows above) | The path |
| `diff --cc` or `diff --combined` | changed | The path |
| Anything else (normal hunks) | changed | The path |

**What each state means for each kind:**

| State | `file_changed` | `file_added` | `file_deleted` | `no_changes_to` |
| --- | --- | --- | --- | --- |
| changed | `verified` | `false` | `false` | `false` |
| added | `verified` | `verified` | `false` | `false` |
| deleted | `verified` | `false` | `verified` | `false` |
| not in diff | `false` | `false` | `false` | `verified` |

### 6.6 Reading test output

- ANSI colour codes (`ESC [ ... m`) are removed before matching.
- Lines are matched one by one. Only the line patterns below are recognised.
- Each recognised line gives counts for passed, failed, errors and skipped.
  Numbers that are not mapped are ignored.

| Runner | Recognised line | Mapping |
| --- | --- | --- |
| pytest | After removing leading and trailing `=` and spaces: a comma-separated list of `N word` parts followed by ` in <seconds>s` (text after that is ignored), or a line starting with `no tests ran`. Example: `40 passed, 2 failed in 1.20s`. | `passed` and `xpassed` to passed; `failed` to failed; `error` and `errors` to errors; `skipped` and `xfailed` to skipped. `deselected`, `warning(s)` and `rerun` are ignored. `no tests ran` gives 0 passed. |
| jest | A line starting with `Tests:` followed by comma-separated `N word` parts. Example: `Tests: 1 failed, 41 passed, 42 total`. A line starting with `Test Suites:` in the same form. | `Tests:` line: `passed` to passed, `failed` to failed, `skipped` and `todo` to skipped, `total` ignored. `Test Suites:` line: `failed` to errors. |
| vitest | A line starting with `Tests` (no colon) followed by `N word` parts separated by a vertical bar, with an optional `(N)` at the end. Example: `Tests  1 failed` then a bar then `41 passed (42)`. A line starting with `Test Files` in the same form. | `Tests` line: `passed`, `failed`, and `skipped` and `todo` to skipped. `Test Files` line: `failed` to errors. |
| go test | Lines starting with `--- PASS: `, `--- FAIL: ` or `--- SKIP: ` with no indent (subtests are indented and not counted). Package lines starting with `ok` plus whitespace, or `FAIL` alone or plus whitespace. Lines starting with `?` are ignored. | Each `--- PASS:` adds 1 passed, `--- FAIL:` 1 failed, `--- SKIP:` 1 skipped. When there is no `--- FAIL:` line, each `FAIL` package line adds 1 error. |
| cargo test | `test result: ok.` or `test result: FAILED.` followed by `N passed; N failed; N ignored; N measured; N filtered out` (text after that is ignored). | `passed`, `failed`, `ignored` to skipped. `measured` and `filtered out` are ignored. |

Combining lines:

- Counts from several lines of the same runner are added up (for example
  cargo test with many crates).
- If recognised lines come from more than one runner, `tests_pass` is
  `unproven`, because the counts cannot be read as one run.
- **go test without `-v`:** with no `--- PASS:`, `--- FAIL:` or `--- SKIP:`
  lines, the passed and skipped counts are unknown. A `FAIL` line makes the
  claim `false`. Otherwise, with at least one `ok` line, a claim with no
  stated count is `verified` and a claim with a stated count is `unproven`.
  Without `-v`, go test does not report skipped tests, so run it with `-v` for
  a full check.

### 6.7 Evidence quotes

`evidence` is always one line of the evidence, without its line ending.

| Kind | Verdict | `evidence` |
| --- | --- | --- |
| `tests_pass` | `false` | The first recognised line that shows a failure, error or 0 passed. |
| `tests_pass` | `verified`, or `unproven` with recognised lines | The last recognised summary line. |
| `file_changed`, `file_added`, `file_deleted` | `verified`, or `false` because the state is wrong | The first line of the first matching entry (the `diff --git` line, or the `--- ` line in a plain diff). |
| `no_changes_to` | `false` | The first line of the first matching entry. |
| `no_changes_to` | `unproven` because of a match inside a folder | The first line of the first matching entry. |
| `command_run` | `verified` | The first matching shell log line, as written (with any `$ ` and `[exit=N] ` prefix). |
| Any | Any other case (path not in the diff, no matching command, evidence not provided, empty or unreadable, outside path) | `null` |

### 6.8 Limits and work per request

- **Claim limit:** a receipt holds at most **200 claims**. A summary that gives
  more gives `422 invalid_request` with the message
  `summary: gives more than 200 claims`. No partial receipt is returned, so a
  `false` claim can never be hidden by the limit.
- **Text limits:** see the maximum lengths in section 7.2. Text that is cut
  ends in `...`, and the `...` counts towards the limit.
- **Safe patterns:** every regular expression must run in linear time: no
  nested quantifiers, no backreferences, and no unbounded lookaround. Patterns
  are applied to one sentence or one line at a time.
- **Read once:** the diff and the shell log are each read once into lookup
  tables (diff paths by full path and by last part). Claims look up these
  tables and never rescan the evidence.
- **Off the event loop:** the check for `POST /v1/receipts` runs in a worker
  thread (a plain `def` FastAPI handler), not in the event loop, so `/health`
  and other requests are still served while a check runs.
- **Test requirement:** a request with the largest allowed inputs (a 20,000
  character summary of repeated trigger words, and 2,000,000 characters of
  repeated lines in each evidence field) must finish in under 2 seconds on a
  typical developer laptop.
- Version 1 has no time-limit error. The bound on work comes from the rules
  above.

---

## 7. Data shapes

### 7.1 Receipt

| Field | Type | Notes |
| --- | --- | --- |
| `id` | string | `rcpt_` followed by 32 lowercase hex characters. Random. For logging only; it cannot be looked up later. |
| `created_at` | string | UTC time in ISO 8601 with seconds, ending in `Z`, such as `2026-12-11T09:30:00Z`. |
| `overall` | string | `"pass"` if no claim is `false`, else `"fail"`. |
| `verdict_counts` | object | `{verified, false, unproven}`, each a whole number of 0 or more. They add up to the number of claims. |
| `claims` | array of Claim | Ordered by `index`. Can be empty. |
| `ignored_sentences` | integer | Number of sentences with no recognised claim. |

### 7.2 Claim

| Field | Type | Notes |
| --- | --- | --- |
| `index` | integer | 0-based position in `claims`. |
| `kind` | string | One of the six claim kinds. |
| `text` | string | The sentence the claim came from, as found in the summary (after list markers are removed). At most 1,000 characters (cut with `...`). |
| `subject` | string or null | File path for file kinds, command for `command_run`, stated test count (as a string such as `"42"`) for `tests_pass`, or `null` when no count is stated. At most 500 characters (longer paths and commands are not recognised, section 6.2). |
| `verdict` | string | `verified`, `false` or `unproven`. |
| `reason` | string | One short sentence that explains the verdict. Wording may change between versions. At most 1,000 characters (cut with `...`). |
| `evidence` | string or null | A short quote from the evidence that the verdict rests on, such as the `diff --git` line, the test summary line or the shell log line. One line only; content per kind in section 6.7. At most 500 characters (cut with `...`). `null` when there is nothing to quote. |

Response size limits:

- A receipt holds at most 200 claims (section 6.8).
- Every cut text ends in `...`, and the `...` counts towards the limit.
- Other strings are short by design: `id` is 37 characters, `created_at` is
  20 characters, and `kind`, `verdict` and `overall` are fixed words.

---

## 8. CLI

The CLI uses the same core as the HTTP API, so the same input gives the same
claims and verdicts.

### 8.1 Commands

```
agent-receipts check --summary FILE [--diff FILE | --git] [--tests FILE] [--log FILE] [--json]
agent-receipts serve [--host HOST] [--port PORT]
agent-receipts --help
```

### 8.2 agent-receipts check

**What it does:** reads the summary and evidence from files, builds a receipt,
prints it, and sets the exit code.

| Option | Required | Meaning | Rules |
| --- | --- | --- | --- |
| `--summary FILE` | Yes | File with the agent's summary. | Same rules as the API `summary` field. |
| `--diff FILE` | No | File with a unified diff. | At most 2,000,000 characters. Cannot be used with `--git`. |
| `--git` | No | Run `git diff HEAD` in the current folder and use its output as the diff. | Cannot be used with `--diff`. Fixed command, limits and caveats below. |
| `--tests FILE` | No | File with test output. | At most 2,000,000 characters. |
| `--log FILE` | No | File with the shell log. | At most 2,000,000 characters. Format in section 6.4. |
| `--json` | No | Print the receipt as JSON (same shape as the API, section 7). | Without it, a short text table is printed. |

Rules:

- All files are read as UTF-8 text. A file that cannot be read or decoded is
  bad input.
- An empty `--diff` file, or `--git` with no changes, counts as "provided but
  empty" (section 3).
- `--git` runs `git` with a fixed argument list, never through a shell.
  Nothing from the summary or evidence is passed to it. It fails as bad input
  if `git` is not installed, the folder is not a git repository, or the
  repository has no commits.
- The receipt goes to standard output. Error messages go to standard error.

**The fixed `--git` command.** The brief's `git diff HEAD`, with flags that
stop the user's git configuration from changing the output or running other
programs:

```
git --no-pager -c core.fsmonitor=false diff --no-ext-diff --no-textconv --no-color --no-renames --no-relative --submodule=short --src-prefix=a/ --dst-prefix=b/ HEAD
```

| Flag | Why |
| --- | --- |
| `--no-pager` | No pager program is started. |
| `-c core.fsmonitor=false` | No file system monitor program is started. |
| `--no-ext-diff`, `--no-textconv` | No external diff or text conversion program is run. |
| `--no-color` | No colour codes that would break diff reading. |
| `--no-renames` | Renames show as a delete plus an add, the same as section 6.5 reads them. |
| `--no-relative` | Paths are always relative to the repository root. |
| `--submodule=short` | Submodule changes keep the normal diff form. |
| `--src-prefix=a/`, `--dst-prefix=b/` | Fixed path prefixes, whatever `diff.noprefix` or `diff.mnemonicPrefix` say. |

- **Timeout:** if `git` has not finished after 30 seconds, it is stopped and
  the check exits with code `2`.
- **Size:** output is read up to 8,000,000 bytes. More than that, or more than
  2,000,000 characters after decoding, exits with code `2`.
- **Decoding:** output is decoded as UTF-8. Bytes that are not valid UTF-8
  (for example a Latin-1 file in the diff) are replaced with U+FFFD, so the
  check still runs.
- A non-zero exit code from `git` exits with code `2`.

**What `--git` cannot see.** `git diff HEAD` shows only uncommitted changes to
files git already tracks:

- New files that are not yet tracked are not shown, so `file_added` claims for
  them are `false`. Running `git add -N <file>` first makes them visible.
- Changes the agent already committed are not shown, so `file_changed`,
  `file_added` and `file_deleted` claims for them are `false`, and
  `no_changes_to` claims for them are `verified`. To check committed work,
  pass a diff against the base commit with `--diff` instead.
- When `--git` is used, the `reason` of every `false` `file_changed`,
  `file_added` and `file_deleted` claim ends with: "Note: --git shows only
  uncommitted changes to tracked files."

**Exit codes**

| Code | Meaning |
| --- | --- |
| 0 | The receipt was built and no claim is `false` (`overall` is `pass`). |
| 1 | The receipt was built and at least one claim is `false`. |
| 2 | Bad input or the check could not run: wrong options, missing or unreadable file, a length limit broken, an invalid character, more than 200 claims, or `--git` failed. No receipt is printed. |

Example, for a CI step:

```
agent-receipts check --summary summary.txt --git --tests pytest.log --log commands.log --json
```

### 8.3 agent-receipts serve

**What it does:** starts the HTTP API from section 5 with uvicorn.

| Option | Required | Default | Rules |
| --- | --- | --- | --- |
| `--host HOST` | No | `127.0.0.1` | Any host or IP address. A non-loopback host needs `AGENT_RECEIPTS_TOKEN`. |
| `--port PORT` | No | `8000` | Whole number from 1 to 65535. |

| Environment variable | Meaning |
| --- | --- |
| `AGENT_RECEIPTS_TOKEN` | When set and not empty, all `/v1/*` requests need `Authorization: Bearer <token>`. |

Rules:

- Loopback hosts are `127.0.0.1` (and the rest of `127.0.0.0/8`), `::1` and
  `localhost`. Any other host, including `0.0.0.0` and `::`, is refused when no
  token is set. The command then prints an error and exits with code `2`.
- When no token is set, requests whose `Host` header is not a loopback name
  are rejected with `421` (section 4.5).
- The token is never printed or logged.
- The server stops on Ctrl+C and exits with code `0`.
- The server does not use TLS. For use across a network, put it behind a
  proxy that adds HTTPS.

---

## 9. Decisions made in this spec

### 9.1 Decisions

The brief left these points open. This spec chose:

1. **Error codes:** `invalid_json` (400), `unauthorized` (401), `not_found`
   (404), `method_not_allowed` (405), `payload_too_large` (413),
   `unsupported_media_type` (415), `invalid_host` (421), `invalid_request`
   (422), `internal_error` (500). FastAPI's own error bodies are replaced with
   the single error shape.
2. **5 MB** means 5,242,880 bytes. Character limits count Unicode code points.
3. **Missing vs empty evidence:** missing or `null` means not provided
   (`unproven`); `""` or only whitespace means provided but empty. For `diff`
   this means "no changes", which lets "no changes" be proven. For
   `test_output` and `shell_log` it proves nothing, so their claims are
   `unproven`: an empty log cannot prove that a command was not run, and many
   clients send `""` for an unset field. Clients must omit or send `null` for
   evidence they do not have.
4. **Whitespace-only summary** is rejected (`422`), even though its length is
   at least 1.
5. **Non-JSON content type** gives `415`; malformed JSON gives `400`. The
   brief only named `422` for field errors.
6. **Receipt `id`** is `rcpt_` plus 32 random hex characters. **`created_at`**
   is UTC ISO 8601 with seconds and a `Z`.
7. **`subject`** for `tests_pass` is the stated count as a string, or `null`.
8. **`evidence`** is a one-line quote (at most 500 characters, including any
   `...`) or `null`. Its content for each kind and verdict is fixed in
   section 6.7.
9. **`ignored_sentences`** is a count (integer), not a list, so the summary
   text is not echoed twice.
10. **One claim per path or command**, so one sentence can give several claims.
11. **Path matching** is case sensitive. A path with a `/` must match the whole
    diff path. A bare file name matches by last part; with several matches the
    verdict is `verified` only when all agree, `false` when none do, and
    `unproven` otherwise. For `no_changes_to`, a bare name touched only inside
    folders is `unproven`. Absolute, home and `..` paths are always
    `unproven`; `\` is read as `/`.
12. **Skipped tests** do not make `tests_pass` false; zero passed tests does.
    A claim with no stated count (such as "all tests pass") is `unproven` when
    any test was skipped, and `reason` gives the skip count. A stated count
    that equals the passed count stays `verified`.
13. **`command_run`** checks that the command ran, not that it succeeded.
14. **Shell log format:** optional `$ ` prompt and optional `[exit=N] ` prefix.
15. **Overall with no claims** is `pass`.
16. **Receipts return 200** even when `overall` is `fail`.
17. **Default port** is `8000`. `/docs`, `/redoc` and `/openapi.json` are off.
    No CORS headers. `Cache-Control: no-store` on `/v1/*`.
18. **Token** compared in constant time; empty `AGENT_RECEIPTS_TOKEN` counts as
    not set; `401` includes `WWW-Authenticate: Bearer`.
19. **CLI exit code 2** also covers a failed `--git` and any other reason the
    check could not run.
20. **Claim rules are complete and normative** (section 6.2): fixed trigger
    phrases, at most 8 words between a trigger and its first path or command,
    lists joined by `,`, `and` and `or`, and each trigger's reach ending at the
    next trigger. The examples in section 6.2.7 are test cases.
21. **Negation, modal and conditional words** (section 6.2.2): a modal or
    conditional word drops the whole sentence; a negation word leaves only
    `no_changes_to` claims. "Did not delete X" and "did not add X" give no
    claim. The rules lean towards ignoring a sentence rather than risking a
    wrong verdict.
22. **"Removed X in PATH"**: `added`, `created`, `removed` and `deleted` give
    `file_changed` when `to`, `in`, `into`, `inside`, `within` or `from` comes
    before the path. The brief's sentence "I removed the unused helper in
    utils.py" gives `file_changed` for `utils.py`.
23. **Paths** need a known extension, a dotfile name, a listed extensionless
    name, or backticks with a `/`. Common framework names such as `Node.js`
    are excluded. Paths with spaces are not recognised in version 1.
24. **Commands without backticks** are one lowercase word that is not a stop
    word.
25. **Unreadable diff:** a non-empty diff with no file entry makes every
    diff-based claim `unproven`.
26. **Diff reading** (section 6.5): a rename is read as a delete of the old
    path plus an add of the new path; a copy adds the new path; mode-only and
    binary entries are changes; only the `a/` and `b/` prefixes are removed.
27. **Test runners** (section 6.6): a fixed line pattern and count mapping per
    runner. Output from more than one runner gives `unproven`. go test without
    `-v` gives no passed count, so a stated count is `unproven`.
28. **Command matching** splits log lines at `&&`, `||`, `;` and `|`, and
    skips leading `NAME=value`, `sudo`, `env`, `time`, `nohup`, `python -m` and
    `python3 -m`. Matching is case sensitive. Quotes are not interpreted.
29. **Output limits:** at most 200 claims per receipt, else `422` (no partial
    receipt, so a `false` claim is never hidden). `text` and `reason` at most
    1,000 characters, `subject` and `evidence` at most 500.
30. **Work per request:** linear-time patterns only, evidence read once into
    lookup tables, and the check run in a worker thread. No time-limit error
    in version 1; a performance test sets the bound.
31. **Body size** is enforced on bytes actually received, including chunked
    bodies. No extra read timeout; uvicorn defaults apply.
32. **Host check:** with no token set, a `Host` header that is not a loopback
    name gives `421 invalid_host`, to block DNS rebinding. With a token set,
    the token already protects `/v1/*`.
33. **Error messages** are built from fixed text and known field names only.
    Unknown field names are not echoed.
34. **Invalid characters:** lone surrogates and NUL in any field give `422`.
    Other control characters are allowed.
35. **The `--git` command** keeps the brief's fixed `git diff HEAD` and adds
    fixed safety flags, a 30 second timeout, a size cap and lossy UTF-8
    decoding (section 8.2). The brief says "fixed argument list" without
    listing the arguments; this spec now lists them. The brief itself was not
    changed by this spec.
36. **`--git` limits** (untracked files, committed changes) are documented in
    section 8.2, and `reason` notes them on `false` file claims.

### 9.2 Open questions

1. Should `command_run` be `false` when the log shows a non-zero exit code for
   a command the agent said it ran successfully?
2. Should `ignored_sentences` be a list of the sentences (for debugging) rather
   than a count?
3. Should `--git` also include untracked new files? `git diff HEAD` does not
   show them, so `file_added` claims for untracked files will be `false`.
4. Should the CLI accept `-` to read the summary from standard input, which is
   handy in agent hooks?
5. Is `8000` the right default port, given it is often used by other local
   tools?
6. Should version 1 publish an OpenAPI document, or keep it off to reduce the
   surface?
