// Agent Receipts: HTTP API (version 1), TypeSpec description.
//
// Source: docs/agent_receipts.apispecs.md (final, reviewed API spec), which
// builds on docs/design-brief.md. There is no code yet; this file describes
// the planned version 1 design, not an implementation.
//
// Scope: the local HTTP API started with `agent-receipts serve`. The CLI
// (`agent-receipts check`) is not an HTTP API and is left out.
//
// Constraint policy used in this file:
// - Schema decorators (@minLength, @maxLength, @pattern, enums, optional vs
//   required) are used where the planned Pydantic v2 request model
//   (extra="forbid") enforces them, including the non-whitespace `summary`
//   rule, or where a response field is a fixed word set (Literal / enum).
// - Response shape limits fixed by the spec (`Receipt.id` format, string
//   length limits, the 200-claim limit, counts and indexes of 0 or more) are
//   also set as schema decorators, so generated schemas and contract tests
//   can see them, even though the server produces rather than validates them.
// - Rules enforced by handler or middleware logic (body byte cap, content
//   type, bearer token, Host check, invalid characters, the 200-claim limit
//   on requests) are described in doc comments together with the error
//   response they produce.
//
// Written for the TypeSpec compiler version 1.19.0.

import "@typespec/http";
import "@typespec/rest";

using Http;
using Rest;

/**
 * Agent Receipts checks each claim in a coding agent's final summary against
 * the real diff, test output and shell log, and returns a receipt that marks
 * each claim as `verified`, `false` or `unproven`.
 *
 * The service is rule based (no LLM, no network calls) and stateless (nothing
 * is stored). The server never runs commands and never reads files named in
 * the input.
 *
 * General rules for all endpoints:
 * - All responses are JSON (`Content-Type: application/json`).
 * - No CORS headers are sent.
 * - Only the routes in this file exist. Any other path gives `404 not_found`.
 *   The FastAPI pages `/docs`, `/redoc` and `/openapi.json` are turned off.
 * - A known path called with a method it does not support gives
 *   `405 method_not_allowed` with an `Allow` header.
 * - Host check: when `AGENT_RECEIPTS_TOKEN` is not set, every request (on
 *   every endpoint, including `/health`) must carry a `Host` header whose name
 *   part is `localhost`, `127.0.0.1`, `[::1]` or the `--host` value the server
 *   was started with (port ignored, name not case sensitive). Any other or
 *   missing `Host` gives `421 invalid_host`. When a token is set, `Host` is not
 *   checked.
 * - Every error, on every endpoint, uses the single `ErrorResponse` shape.
 */
@service(#{ title: "Agent Receipts API" })
@server("http://127.0.0.1:8000", "Default local server (agent-receipts serve).")
namespace AgentReceipts;

// ---------------------------------------------------------------------------
// Authentication
// ---------------------------------------------------------------------------

/**
 * Authentication for `/v1/*` paths.
 *
 * - When the environment variable `AGENT_RECEIPTS_TOKEN` is not set (or is
 *   empty), no authentication is needed (`NoAuth`).
 * - When it is set, every request to a path under `/v1/` must send
 *   `Authorization: Bearer <token>`. The word `Bearer` is not case sensitive;
 *   the token is case sensitive, must match exactly and is compared in
 *   constant time.
 * - A missing, malformed or wrong header gives `401 unauthorized` with the
 *   response header `WWW-Authenticate: Bearer`.
 * - `/health` never needs a token.
 *
 * The check is done by server logic, not by the request model.
 */
alias V1Auth = BearerAuth | NoAuth;

// ---------------------------------------------------------------------------
// Shared enums
// ---------------------------------------------------------------------------

/** The claim kinds version 1 recognises. */
enum ClaimKind {
  /** The tests passed, optionally with a stated count. Checked against `test_output`. */
  tests_pass: "tests_pass",

  /** A file was changed. Checked against `diff`. */
  file_changed: "file_changed",

  /** A new file was added. Checked against `diff`. */
  file_added: "file_added",

  /** A file was removed. Checked against `diff`. */
  file_deleted: "file_deleted",

  /** A command was run. Checked against `shell_log`. */
  command_run: "command_run",

  /** A file was left alone. Checked against `diff`. */
  no_changes_to: "no_changes_to",
}

/** The verdict for one claim. */
enum Verdict {
  /** The evidence supports the claim. */
  verified: "verified",

  /** The evidence contradicts the claim. */
  `false`: "false",

  /** The evidence needed to decide is missing, or cannot be read. */
  unproven: "unproven",
}

/** The overall result of a receipt. */
enum Overall {
  /** No claim is `false` (also the result when there are no claims). */
  pass: "pass",

  /** At least one claim is `false`. */
  fail: "fail",
}

/** Names of the evidence fields a claim kind is checked against. */
enum EvidenceField {
  diff: "diff",
  test_output: "test_output",
  shell_log: "shell_log",
}

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

/** Fixed error codes. Safe to match in code. */
enum ErrorCode {
  /** 400: the body is not valid JSON, not UTF-8, or not a JSON object. */
  invalid_json: "invalid_json",

  /** 401: a token is required and the `Authorization` header is missing, malformed or wrong. */
  unauthorized: "unauthorized",

  /** 404: the path does not exist. */
  not_found: "not_found",

  /** 405: the path exists but not with this HTTP method. */
  method_not_allowed: "method_not_allowed",

  /** 413: the request body is larger than 5,242,880 bytes. */
  payload_too_large: "payload_too_large",

  /** 415: `POST /v1/receipts` without `Content-Type: application/json`. */
  unsupported_media_type: "unsupported_media_type",

  /** 421: no token is set and the `Host` header is not a loopback name. */
  invalid_host: "invalid_host",

  /** 422: the JSON is valid but breaks a field rule, or gives more than 200 claims. */
  invalid_request: "invalid_request",

  /** 500: an unexpected server fault. */
  internal_error: "internal_error",
}

/**
 * The inner error object.
 *
 * `message` is built only from fixed text, optionally with one of the four
 * known field names (`summary`, `diff`, `test_output`, `shell_log`) and a
 * fixed number such as a limit. It never contains input values, unknown field
 * names, the token, or framework error text. Wording may change between
 * versions.
 */
model ErrorDetail<Code extends ErrorCode = ErrorCode> {
  /** A fixed error code. */
  code: Code;

  /** A short, human readable message. */
  message: string;
}

/** The single error shape used by every error response: `{"error": {"code", "message"}}`. */
model ErrorResponse<Code extends ErrorCode = ErrorCode> {
  error: ErrorDetail<Code>;
}

/**
 * Headers of error responses outside `/v1/*`: the `/health` errors and the
 * `404` for unknown paths.
 */
model ErrorHeaders {
  /** Always `application/json`. */
  @header contentType: "application/json";

  /** Not required outside `/v1/*`; the spec only requires it on `/v1/*`. */
  @header("Cache-Control") cacheControl?: "no-store";
}

/** Headers of every error response from a `/v1/*` path. */
model V1ErrorHeaders {
  /** Always `application/json`. */
  @header contentType: "application/json";

  /** Always `no-store`: responses from `/v1/*` are never cached. */
  @header("Cache-Control") cacheControl: "no-store";
}

/*
 * Errors used only by `/v1/*` operations carry `V1ErrorHeaders`. Errors used
 * by both `/health` and `/v1/*` (405, 421, 500) take the header model as a
 * template parameter: the default `ErrorHeaders` is used on `/health`, and the
 * `/v1` operations use them with `V1ErrorHeaders`.
 */

/** 400: the body is not valid JSON, not valid UTF-8, or not a JSON object. */
@error
model InvalidJsonError {
  @statusCode statusCode: 400;
  ...V1ErrorHeaders;
  @body body: ErrorResponse<ErrorCode.invalid_json>;
}

/**
 * 401: a token is required (`AGENT_RECEIPTS_TOKEN` is set) and the
 * `Authorization` header is missing, malformed or wrong.
 */
@error
model UnauthorizedError {
  @statusCode statusCode: 401;
  ...V1ErrorHeaders;

  /** Always `Bearer`. */
  @header("WWW-Authenticate") wwwAuthenticate: "Bearer";

  @body body: ErrorResponse<ErrorCode.unauthorized>;
}

/**
 * 404: the path does not exist. Returned for any route not described in this
 * file, so it is not attached to any operation.
 */
@error
model NotFoundError {
  @statusCode statusCode: 404;
  ...ErrorHeaders;
  @body body: ErrorResponse<ErrorCode.not_found>;
}

/** 405: the path exists but not with this HTTP method. */
@error
model MethodNotAllowedError<Headers extends {} = ErrorHeaders> {
  @statusCode statusCode: 405;
  ...Headers;

  /** The methods allowed on this path, such as `GET, HEAD` or `POST`. */
  @header("Allow") allow: string;

  @body body: ErrorResponse<ErrorCode.method_not_allowed>;
}

/**
 * 413: the request body is larger than 5 MB (5,242,880 bytes).
 *
 * Enforced by server logic on the bytes actually received, before the body is
 * parsed: when `Content-Length` is above the cap the body is not read; for
 * other bodies (including chunked bodies) reading stops as soon as more than
 * 5,242,880 bytes have arrived.
 */
@error
model PayloadTooLargeError {
  @statusCode statusCode: 413;
  ...V1ErrorHeaders;
  @body body: ErrorResponse<ErrorCode.payload_too_large>;
}

/**
 * 415: `Content-Type` is missing or is not `application/json`. A charset
 * parameter such as `; charset=utf-8` is allowed.
 */
@error
model UnsupportedMediaTypeError {
  @statusCode statusCode: 415;
  ...V1ErrorHeaders;
  @body body: ErrorResponse<ErrorCode.unsupported_media_type>;
}

/**
 * 421: no token is set and the `Host` header is missing or its name part is
 * not `localhost`, `127.0.0.1`, `[::1]` or the `--host` value. Blocks DNS
 * rebinding pages from reaching the token-less local server.
 */
@error
model InvalidHostError<Headers extends {} = ErrorHeaders> {
  @statusCode statusCode: 421;
  ...Headers;
  @body body: ErrorResponse<ErrorCode.invalid_host>;
}

/**
 * 422: the JSON is valid but breaks a field rule: an unknown field, a wrong
 * type, a missing `summary`, a length limit, an invalid character, or more
 * than 200 claims. The message names the first field that failed, for example
 * `diff: must be at most 2000000 characters`, `extra field not allowed`, or
 * `summary: gives more than 200 claims`.
 */
@error
model InvalidRequestError {
  @statusCode statusCode: 422;
  ...V1ErrorHeaders;
  @body body: ErrorResponse<ErrorCode.invalid_request>;
}

/**
 * 500: an unexpected server fault. The message is generic; details go to the
 * server log only.
 */
@error
model InternalError<Headers extends {} = ErrorHeaders> {
  @statusCode statusCode: 500;
  ...Headers;
  @body body: ErrorResponse<ErrorCode.internal_error>;
}

// ---------------------------------------------------------------------------
// Health
// ---------------------------------------------------------------------------

/** Body of `GET /health`. */
model HealthStatus {
  /** Always `ok`. */
  status: "ok";

  /** The installed `agent_receipts` package version, such as `1.0.0`. */
  version: string;
}

/** 200 response of `GET /health`. */
model HealthResponse {
  @statusCode statusCode: 200;
  @header contentType: "application/json";
  @body body: HealthStatus;
}

/**
 * Server health. Always open, even when `AGENT_RECEIPTS_TOKEN` is set; the
 * `Authorization` header is ignored. The Host check still applies.
 */
@route("/health")
@useAuth(NoAuth)
namespace Health {
  /**
   * Tells you the server is running and which version it is. Does no other
   * work. Any query string is ignored. Returns no secrets and no settings
   * other than the version.
   */
  @get
  @summary("Check the server is up")
  op getHealth():
    | HealthResponse
    | MethodNotAllowedError
    | InvalidHostError
    | InternalError;

  /** Same as `GET /health` without a body. */
  @head
  @summary("Check the server is up (HEAD)")
  op headHealth(): {
    @statusCode statusCode: 200;
  } | MethodNotAllowedError | InvalidHostError | InternalError;
}

// ---------------------------------------------------------------------------
// Version 1 API
// ---------------------------------------------------------------------------

/**
 * Version 1 operations. Every path under `/v1/` needs
 * `Authorization: Bearer <token>` when `AGENT_RECEIPTS_TOKEN` is set, and
 * every response carries `Cache-Control: no-store`.
 */
@route("/v1")
@useAuth(V1Auth)
namespace V1 {
  // ----- Claim kinds -------------------------------------------------------

  /** One claim kind the tool can recognise. */
  model ClaimKindInfo {
    /** The kind name, as used in receipts. */
    kind: ClaimKind;

    /** Plain English description. Text may change between versions. */
    description: string;

    /** Evidence field names the kind is checked against. */
    checked_against: EvidenceField[];
  }

  /** Body of `GET /v1/claim-kinds`. */
  model ClaimKindList {
    /**
     * Always the six kinds, in this order: `tests_pass`, `file_changed`,
     * `file_added`, `file_deleted`, `command_run`, `no_changes_to`.
     */
    claim_kinds: ClaimKindInfo[];
  }

  /** 200 response of `GET /v1/claim-kinds`. */
  model ClaimKindListResponse {
    @statusCode statusCode: 200;
    @header contentType: "application/json";
    @header("Cache-Control") cacheControl: "no-store";
    @body body: ClaimKindList;
  }

  /** The fixed list of claim kinds. */
  @route("/claim-kinds")
  namespace ClaimKinds {
    /**
     * Lists every claim kind version 1 can recognise, with a short description
     * and the evidence each kind is checked against. The list is fixed for a
     * given version. No input; any query string is ignored.
     */
    @get
    @summary("List claim kinds")
    op listClaimKinds():
      | ClaimKindListResponse
      | UnauthorizedError
      | MethodNotAllowedError<V1ErrorHeaders>
      | InvalidHostError<V1ErrorHeaders>
      | InternalError<V1ErrorHeaders>;

    /** Same as `GET /v1/claim-kinds` without a body. */
    @head
    @summary("List claim kinds (HEAD)")
    op headClaimKinds(): {
      @statusCode statusCode: 200;
      @header("Cache-Control") cacheControl: "no-store";
    }
      | UnauthorizedError
      | MethodNotAllowedError<V1ErrorHeaders>
      | InvalidHostError<V1ErrorHeaders>
      | InternalError<V1ErrorHeaders>;
  }

  // ----- Receipts ----------------------------------------------------------

  /**
   * Request body of `POST /v1/receipts`.
   *
   * Planned as a Pydantic v2 model with `extra="forbid"`: any other field
   * gives `422 invalid_request` (message `extra field not allowed`).
   *
   * Lengths are counted in Unicode code points. Strings are used as sent; the
   * server does not trim them. Line endings `\n` and `\r\n` are both accepted.
   *
   * `summary` must contain at least one character that is not whitespace
   * (`422 invalid_request`); this is set as a @pattern on the field.
   *
   * Behaviour enforced by server logic rather than by schema constraints:
   * - Every string field may hold only valid Unicode and must not contain NUL
   *   (U+0000). A lone surrogate escape (such as `\ud800`) or NUL gives
   *   `422 invalid_request` with the message
   *   `<field>: contains an invalid character`. Other control characters
   *   are allowed.
   * - The whole body is at most 5,242,880 bytes (`413 payload_too_large`).
   * - A summary that gives more than 200 claims gives `422 invalid_request`
   *   (`summary: gives more than 200 claims`). No partial receipt is returned.
   *
   * Evidence fields: missing and `null` both mean "not provided" (claims that
   * need it become `unproven`). `""` or only whitespace means "provided but
   * empty": for `diff` it means no files changed; for `test_output` and
   * `shell_log` it proves nothing (claims become `unproven`). Clients must
   * omit the field or send `null` when evidence is not available.
   */
  model ReceiptRequest {
    /** The agent's final message, as plain text. 1 to 20,000 characters, not only whitespace. */
    @minLength(1)
    @maxLength(20000)
    @pattern("\\S")
    summary: string;

    /**
     * Unified diff text, as from `git diff`. At most 2,000,000 characters.
     * Send `""` only when you know no files changed.
     */
    @maxLength(2000000)
    diff?: string | null;

    /** Raw output of one test run. At most 2,000,000 characters. */
    @maxLength(2000000)
    test_output?: string | null;

    /**
     * The commands the agent ran, one per line. At most 2,000,000 characters.
     * A line may start with `$ ` and/or `[exit=N] `; blank lines and lines
     * starting with `#` are skipped.
     */
    @maxLength(2000000)
    shell_log?: string | null;
  }

  /** Counts of each verdict. They add up to the number of claims. */
  model VerdictCounts {
    /** Number of `verified` claims (0 or more). */
    @minValue(0)
    verified: int32;

    /** Number of `false` claims (0 or more). */
    @minValue(0)
    `false`: int32;

    /** Number of `unproven` claims (0 or more). */
    @minValue(0)
    unproven: int32;
  }

  /** One claim found in the summary, with its verdict. */
  model Claim {
    /** 0-based position in `claims`, in the order the claims appear in the summary. */
    @minValue(0)
    index: int32;

    /** The claim kind. */
    kind: ClaimKind;

    /**
     * The sentence the claim came from, as found in the summary (after list
     * markers are removed). At most 1,000 characters; longer text is cut and
     * ends in `...` (counted in the limit).
     */
    @maxLength(1000)
    text: string;

    /**
     * File path for file kinds, command for `command_run`, stated test count
     * as a string (such as `"42"`) for `tests_pass`, or `null` when no count is
     * stated. At most 500 characters (longer paths and commands are not
     * recognised).
     */
    @maxLength(500)
    subject: string | null;

    /** The verdict. */
    verdict: Verdict;

    /**
     * One short sentence that explains the verdict. Wording may change between
     * versions. At most 1,000 characters (cut with `...`).
     */
    @maxLength(1000)
    reason: string;

    /**
     * A one-line quote from the evidence that the verdict rests on, without
     * its line ending, such as the `diff --git` line, the test summary line or
     * the shell log line. At most 500 characters (cut with `...`). `null` when
     * there is nothing to quote.
     */
    @maxLength(500)
    evidence: string | null;
  }

  /** The result of checking a summary. Nothing is stored. */
  model Receipt {
    /**
     * `rcpt_` followed by 32 random lowercase hex characters (37 characters in
     * all). For logging only; it cannot be looked up later.
     */
    @pattern("^rcpt_[0-9a-f]{32}$")
    id: string;

    /** UTC time in ISO 8601 with seconds, ending in `Z`, such as `2026-12-11T09:30:00Z`. */
    created_at: utcDateTime;

    /** `pass` if no claim is `false`, else `fail`. `pass` when there are no claims. */
    overall: Overall;

    /** Counts of each verdict. */
    verdict_counts: VerdictCounts;

    /** The claims, ordered by `index`. Can be empty. At most 200 claims. */
    @maxItems(200)
    claims: Claim[];

    /** Number of sentences with no recognised claim. */
    @minValue(0)
    ignored_sentences: int32;
  }

  /**
   * 200 response of `POST /v1/receipts`. Returned even when `overall` is
   * `fail`: the HTTP status says whether the check ran, not whether the agent
   * told the truth.
   */
  model ReceiptResponse {
    @statusCode statusCode: 200;
    @header contentType: "application/json";
    @header("Cache-Control") cacheControl: "no-store";
    @body body: Receipt;
  }

  /** Receipts: check a summary against evidence. */
  @route("/receipts")
  namespace Receipts {
    /**
     * Takes the agent's summary and any evidence, and returns a receipt:
     * splits the summary into sentences, finds the claims, checks each claim
     * against the evidence, counts the verdicts and sets `overall`.
     *
     * The server only reads the text sent. It never runs a command and never
     * opens a file named in the summary or the evidence. The check runs in a
     * worker thread. The result for the same input is always the same, except
     * `id` and `created_at`. Unreadable evidence does not cause an error;
     * claims that need it become `unproven`. A summary with no recognised
     * claims is valid and returns `claims: []`, all counts `0` and
     * `overall: "pass"`. Any query string is ignored.
     *
     * Order of checks: host, then route and method, then authentication, then
     * body size, then content type, then JSON parsing, then field rules, then
     * the claim limit.
     */
    @post
    @summary("Check a summary and get a receipt")
    op createReceipt(
      /**
       * Must be `application/json`; a charset parameter such as
       * `; charset=utf-8` is allowed. Missing or other types give
       * `415 unsupported_media_type`. The body must be UTF-8.
       */
      @header contentType: "application/json",

      @body body: ReceiptRequest,
    ):
      | ReceiptResponse
      | InvalidJsonError
      | UnauthorizedError
      | MethodNotAllowedError<V1ErrorHeaders>
      | PayloadTooLargeError
      | UnsupportedMediaTypeError
      | InvalidHostError<V1ErrorHeaders>
      | InvalidRequestError
      | InternalError<V1ErrorHeaders>;
  }
}

/*
Open questions (carried over from section 9.2 of the API spec, plus points
raised while writing this TypeSpec):

1. Should `command_run` be `false` when the log shows a non-zero exit code for
   a command the agent said it ran successfully? (spec 9.2.1)
2. Should `ignored_sentences` be a list of sentences rather than a count?
   (spec 9.2.2)
3. Is `8000` the right default port? (spec 9.2.5) The @server URL above uses it.
4. Should version 1 publish an OpenAPI document? (spec 9.2.6) This TypeSpec
   documents the API but the server is planned with `/openapi.json` turned off.
5. The spec does not define "whitespace" for the `summary` rule. Choice made:
   whitespace is the Unicode whitespace set matched by `\s` in regular
   expressions, and `summary` carries `@pattern("\\S")` (at least one
   character that is not whitespace). The NUL / lone surrogate rule is still
   described as behaviour on `ReceiptRequest` rather than as a @pattern.
6. The spec says `GET` endpoints also allow `HEAD`, but does not say how HEAD
   is wired (FastAPI does not add HEAD automatically) or what a HEAD error
   response looks like. HEAD operations are modelled with no body and the
   same error set as GET.
7. The `405` responses list the allowed methods in `Allow`; the exact value
   format (for example `GET, HEAD`) is not fixed by the spec.
8. The `Receipt.id` format (`rcpt_` plus 32 lowercase hex), the response
   length limits (`text`, `reason` at most 1,000; `subject`, `evidence` at
   most 500) and the 200-claim limit on `claims` are produced by server logic,
   not validated by a model. Choice made: they are still set as @pattern,
   @maxLength and @maxItems, because the spec lists them as part of the data
   shape.
9. Integer fields (`index`, counts, `ignored_sentences`) are modelled as
   int32 with @minValue(0); the spec says "whole number of 0 or more".
10. Whether the `/health` error responses (405, 421, 500) carry
    `Cache-Control: no-store` is not stated; the spec only requires it on
    `/v1/*`. Choice made: the header is required on every error used by the
    `/v1` operations (`V1ErrorHeaders`) and optional on the `/health` errors
    and the `404` (`ErrorHeaders`).
*/
