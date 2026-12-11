# Agent Receipts: API specification gaps and opportunities (version 1)

Reviewed: `docs/agent_receipts.apispecs.md`
Compared against: `docs/design-brief.md` (source of truth)

This review checks the API specification against the planned design. It does not ask for new design features. Where the spec made its own choice on something the brief left open, the choice is reviewed only for safety, consistency and complexity.

Rules used:

- Disposition: every High or Medium item is Address. Every Low item is Defer.
- Section numbers (for example 6.3) refer to the API specification.
- Items are numbered G-01 and up, sorted by priority.

Checks that came up clean (no finding): the endpoint list and response fields match the brief; the 5 MB, 20,000 and 2,000,000 limits match the brief; unknown fields give 422; the token rule and the loopback bind rule match the brief; `/health` stays open; the error shape is single and consistent; the example receipt adds up (counts, id format, order).

## G-01: Claim matching rules are given only as examples

**Description:** Section 6.2 says matching uses 'fixed regular expressions per kind', but the trigger table is headed 'Trigger words (examples)'. The real patterns are not stated. Open points: which verb goes with which path in 'Created a.py and updated b.py'; how far a path may sit from its verb ('added ... to PATH'); whether 'fixed', 'edited' and 'refactored' (not in the brief) need a path; what 'new file' alone does.

**Why it matters:** Section 6 says its aim is to let a reader 'predict a verdict'. With examples only, two implementers will build different parsers and tests cannot be written from the spec.

**Recommended action:** Replace the examples with a complete, normative list: every trigger phrase, the allowed words between trigger and subject, and the rule that pairs each verb with each path in a list. Add a table of sentence-to-claims examples, including edge cases, that can be used as test cases.

**Priority:** High

**Disposition:** Done

## G-02: Negation, tense and mood are only handled for no_changes_to

**Description:** Only 'did not touch', 'didn't change' and 'left X unchanged' are treated as negation. Triggers such as 'run' and 'ran' have no negation rule. 'I did not run `pytest`', 'I could not run the tests', 'Run `npm test` to verify' and 'You can run `make`' all look like command_run claims. The same gap applies to 'did not delete a.py', 'did not add b.py' and 'tests should pass'.

**Why it matters:** An honest agent that admits it skipped a step gets a `false` verdict, and `overall` becomes `fail`. In CI this blocks an honest summary. Suggestions and plans are also scored as past facts, which can give false `verified` results.

**Recommended action:** State that a sentence with negation, modal words (should, could, can, will), conditionals or imperatives is not a claim for any kind, and list the exact words. Add examples for each. Decide and state what 'did not delete X' and 'did not add X' do (ignored, or a new rule).

**Priority:** High

**Disposition:** Done

## G-03: Test runner parsing is not defined, and the rule cannot work for go test

**Description:** Section 6.3 says a runner summary must show 'at least 1 passed', 'failed' and 'errors'. It names pytest, jest, vitest, go test and cargo test but gives no line formats. `go test` normally prints only `ok pkg 0.1s` or `FAIL pkg`, with no pass count. Jest and vitest print `Tests: 1 failed, 41 passed, 42 total` and vitest differs in layout. Cargo prints `test result: ok. 5 passed; 0 failed; 1 ignored`. Pytest has many forms (`1 passed, 1 warning`, `no tests ran`, `1 error`, `xfailed`, `deselected`).

**Why it matters:** Verdicts for tests_pass, the most common claim in the brief, depend on this parsing. For go test the count rule cannot be met, so the spec is not implementable as written. Counting 'ignored', 'todo', 'xfailed' or 'deselected' wrongly gives wrong verdicts.

**Recommended action:** Add a per-runner table: the line pattern recognised, which numbers map to passed, failed, errors and skipped, and how a missing count is handled (for example go test without -v is `unproven` for a stated count, and `verified` for 'all tests pass' only when every package line is `ok`). Say what happens when output from two different runners appears together.

**Priority:** High

**Disposition:** Done

## G-04: Unparseable or garbage diff text gives verified or false results instead of unproven

**Description:** The spec says unreadable test output makes claims `unproven`, but says nothing for a diff that is non-empty and has no valid file entries (for example `"hello"`, an error message, or `"\n"`). Strings are 'used as sent' and not trimmed, so `"\n"` is not the empty string. With no files found, `file_changed` becomes `false` and `no_changes_to` becomes `verified`.

**Why it matters:** A client that sends the wrong text (an error page, a truncated diff, colourised output) can get `verified` for 'did not touch config.yaml'. A verified result from unreadable evidence is the worst kind of error for this tool.

**Recommended action:** Define when a diff counts as 'provided but empty' (exactly empty, or whitespace only) and when it counts as unreadable (non-empty with no recognised file header). Unreadable diff makes every diff-based claim `unproven`. Do the same for shell_log lines that are all comments or malformed.

**Priority:** High

**Disposition:** Done

## G-05: No limit on the number of claims or on the size of response text

**Description:** Input is capped (20,000 characters of summary), but output is not. Each claim copies the whole sentence into `text`, and decision 10 creates one claim per path or command. A single 20,000 character sentence such as 'Updated a.py b.py c.py ...' can hold thousands of paths. That gives thousands of claims, each with a 20,000 character `text`, so the response can be hundreds of megabytes. `subject` and `reason` also have no maximum length.

**Why it matters:** A small request can force a very large response and high memory use. This breaks the 'simple and secure' goal and is easy to trigger by accident.

**Recommended action:** Set limits and write them down: a maximum number of claims per receipt, a maximum length for `text` and `subject` (cut with `...` like `evidence`), and a rule for what happens when the claim limit is reached (for example extra claims are dropped and counted, or a 422 is returned). Add maximum lengths to every response string in section 7.

**Priority:** High

**Disposition:** Done

## G-06: Suffix path matching can give wrong verified and false results

**Description:** Section 6.3 matches a claimed path to any diff path that ends with `/` plus the claimed path. 'did not touch config.yaml' becomes `false` if the diff changes `deploy/config.yaml`, even though the root file is untouched. 'Updated src/api.py' is `verified` if the diff changes `vendor/src/api.py`. The spec also does not cover absolute paths, `../`, backslashes, case, or `a/` and `b/` prefixes.

**Why it matters:** Both wrong directions occur: a false accusation, and a false confirmation. The first is worst for no_changes_to, where a bare file name is the normal way to write the claim.

**Recommended action:** Define exact rules: a claim with a directory part must match the whole path from the repo root; a bare file name matches by suffix only for file_changed, file_added and file_deleted, and should become `unproven` when several diff paths match. State case sensitivity, and how absolute and Windows paths are treated.

**Priority:** Medium

**Disposition:** Done

## G-07: The word 'path' and the word 'command' are matched too loosely

**Description:** A path is 'a word that contains a `.` or a `/`'. That matches 'and/or', 'e.g.', 'i.e.', '3.11', 'Node.js' and 'I/O'. Files with no dot or slash (`Makefile`, `Dockerfile`, `LICENSE`) are never matched. Without backticks, a command is 'the single word after ran', so 'I ran the tests' gives the command `the`, and 'ran all tests' gives `all`. Trailing punctuation and paths with spaces are not covered.

**Why it matters:** These make wrong claims that then get a `false` verdict, for example `file_changed` for 'and/or'. They also hide real claims. Section 5.3 promises predictable results, and this is where users will see surprises.

**Recommended action:** Tighten the rules: require a known extension or a `/` with a path-like pattern, allow a short list of extensionless names, strip trailing punctuation, and skip stop words after 'ran' (the, all, my, some, tests). Add examples of words that are not paths.

**Priority:** Medium

**Disposition:** Done

## G-08: The sentence 'I removed the unused helper in utils.py' (the brief's own example) has no defined result

**Description:** The brief uses this exact sentence as a typical summary line. In the spec, `file_deleted` fires on 'removed' or 'deleted' followed by a path. The helper is removed from the file, not the file itself. The spec does not say if this is ignored, `file_deleted` (so `false`), or `file_changed`.

**Why it matters:** If it becomes `file_deleted`, a true statement gets `false`. If it is ignored, the brief's own example summary produces no claim for this sentence. Either way the reader cannot tell.

**Recommended action:** State the result for this sentence and for 'removed X from PATH'. A simple safe choice: 'removed/deleted' is `file_deleted` only when the object is the path itself; otherwise treat it as `file_changed` for that path or ignore it. Add this sentence to the examples.

**Priority:** Medium

**Disposition:** Done

## G-09: Diff parsing rules are missing

**Description:** Section 6.3 uses words such as 'changed, added or renamed', 'new file' and 'deletes' without saying how each is read from the diff. Open points: renames (old path, new path, or both); a deleted file when the claim is `file_changed`; binary files; mode-only changes; copied files; `--no-prefix` or `i/ w/` prefixes; `/dev/null` markers; quoted paths for names with spaces or non-ASCII characters; combined (merge) diffs.

**Why it matters:** Different parsers give different verdicts on common real diffs. Renames and new-file detection are central to file_added and file_deleted.

**Recommended action:** Add a short diff-reading table: which header line sets each state (`new file mode`, `deleted file mode`, `rename from/to`, `--- /dev/null`), which paths are recorded for a rename, and what `file_changed` does for added, deleted, renamed, mode-only and binary entries.

**Priority:** Medium

**Disposition:** Done

## G-10: Command matching in the shell log is too strict for real logs

**Description:** A claimed command matches a line only if the line equals it or starts with it plus a space. 'ran `npm run lint`' does not match `cd app && npm run lint`, `FOO=1 npm run lint`, `sudo npm run lint` or `npx eslint`. 'I ran pytest' does not match `python -m pytest`. The spec does not say if matching is case sensitive, or how tabs and quotes are treated.

**Why it matters:** A command the agent really ran can get `false`. That is a wrong accusation, found by a simple log format difference.

**Recommended action:** Say plainly that matching is by line start and that chained or wrapped commands do not match, and decide whether that should give `false` or `unproven`. Or define splitting on `&&`, `;` and `|` and skipping leading `VAR=value` words. State case sensitivity and whitespace rules.

**Priority:** Medium

**Disposition:** Done

## G-11: Skipped tests are verified silently, and the count is not machine readable

**Description:** Decision 12 says skipped tests do not make `tests_pass` false and are mentioned in `reason`. The brief names 'a test was skipped' as a main way summaries are wrong. `reason` wording 'may change between versions', so a program cannot read the skip count. The spec itself lists this as open question 1.

**Why it matters:** 'All tests pass' becomes `verified` when many tests were skipped. That is the exact failure the product exists to catch, and a consumer cannot detect it.

**Recommended action:** Pick one answer now. Safer choice: when any test was skipped and the claim is a bare 'all tests pass', return `unproven` with the skip count in `reason`. If keeping `verified`, add a stable field (for example a `skipped` number) so tools can see it. Remove the item from the open questions once decided.

**Priority:** Medium

**Disposition:** Done

## G-12: Meaning of an empty string is defined only for diff

**Description:** Section 3 and 5.3 say `""` means 'provided but empty' and explain only `diff`. By the general table, `shell_log: ""` makes every command_run `false`, and `test_output: ""` makes tests_pass `unproven`. These two behave differently, and neither is explained. Many client libraries send `""` for an unset field.

**Why it matters:** A client that sends all three fields with `""` for 'I have no log' gets false verdicts and a `fail`, or false 'no changes' proof. Decision 3 makes this trade-off but only argues the diff case.

**Recommended action:** State the result for an empty string for each of the three fields, and say clearly in the field table that clients must omit or send `null` when evidence is not available. Consider treating an empty `shell_log` like an empty `test_output`, or explain why not.

**Priority:** Medium

**Disposition:** Done

## G-13: No bound on the work done per request

**Description:** Matching uses regular expressions over up to 20,000 characters of summary, and the diff, test output and log can each be 2,000,000 characters. The spec sets no rule on linear-time matching, on a time limit, or on how the endpoint runs. Path matching can also be claims x diff files. If the handler is `async` and CPU-bound, one slow request stalls `/health` and all other requests.

**Why it matters:** A crafted summary or diff can cause very slow matching (regex backtracking) and make the server unresponsive. The spec says the server is meant to be safe for use in hooks and CI.

**Recommended action:** Add a requirement that patterns must not backtrack badly (no nested quantifiers; test with long repeated input), that diff paths are indexed once (not rescanned per claim), and that CPU work runs outside the event loop or has a time limit with a stated error (for example 500 or 503 with a fixed code).

**Priority:** Medium

**Disposition:** Done

## G-14: How the 5 MB limit is enforced is not stated

**Description:** Section 4.4 says 413 is given 'before the body is parsed'. It does not say how this works when there is no `Content-Length` (chunked upload), or when the declared length is wrong. The spec also sets no timeout for slow or stalled bodies.

**Why it matters:** Checking only the `Content-Length` header lets chunked requests skip the limit. Reading everything first defeats the purpose. A slow sender can hold a connection open for a long time.

**Recommended action:** State that the limit applies to bytes actually read (stop and return 413 once exceeded), and that a declared length above the limit is rejected early. Add a read timeout value, or say that it is left to uvicorn defaults.

**Priority:** Medium

**Disposition:** Done

## G-15: 'Browser pages on other origins cannot call the API' is not accurate

**Description:** Section 4.5 says that with no CORS headers other origins cannot call the API. Without CORS headers, the browser still sends simple requests (it just hides the reply), and a DNS rebinding page can reach `127.0.0.1` as if same origin. No `Host` header check is specified.

**Why it matters:** The sentence gives a false sense of safety for the default, token-less mode. A web page opened by the user could send text to the local server and read the answer.

**Recommended action:** Reword the statement to what is true. Add a rule to reject requests whose `Host` header is not a loopback name or the configured host (421 or 403 with a fixed code), or state that the risk is accepted and why.

**Priority:** Medium

**Disposition:** Done

## G-16: Error messages may echo input, against the stated promise

**Description:** Section 4.6 says `error.message` 'never contains the token or the input text'. But section 4.7 gives `extra field not allowed: foo`, which repeats a name chosen by the client. Pydantic's default error output also includes the offending input value. The spec does not say how its messages are built.

**Why it matters:** The promise is a security rule. If an implementation copies Pydantic's output, large or secret text can come back in errors and logs.

**Recommended action:** Say that messages are built only from a fixed text plus the known field names, and that unknown field names are either dropped or cut to a short length and escaped. Add a test requirement for this.

**Priority:** Medium

**Disposition:** Done

## G-17: CLI --git limits are documented only as an open question

**Description:** `git diff HEAD` does not show untracked files and does not show changes the agent already committed. Open question 4 mentions untracked files. Section 8.2 says nothing. Agents commonly create new files and commit.

**Why it matters:** A CI run with `--git` gives `false` for most file_added claims and for any committed change, and exits 1. Users reading only section 8.2 will not know why.

**Recommended action:** Add a plain note to 8.2 that `--git` shows only uncommitted changes to tracked files, with the effect on file_added and file_changed claims. Suggest that the `reason` text mention this when `--git` is used. Keep the brief's command as it is.

**Priority:** Medium

**Disposition:** Done

## G-18: The git invocation is 'fixed' but its output still depends on the user's git configuration

**Description:** Section 8.2 runs exactly `git diff HEAD`. User or repo configuration can change the output: `diff.external` or textconv drivers (which run other programs), `color.ui=always` (escape codes break parsing), `diff.noprefix`, `diff.mnemonicPrefix`, `diff.renames`, `core.quotepath`, and a pager. The spec sets no timeout, no output size limit, and no handling for output that is not UTF-8.

**Why it matters:** The claim that nothing else is run is not strictly true when a diff driver is configured. Changed output formats will break the diff parser from G-09. A diff that contains a Latin-1 file makes the whole check exit 2.

**Recommended action:** Keep the fixed command but state its fixed safety flags (for example `--no-ext-diff`, `--no-textconv`, `--no-color`, `--no-pager`) and a fixed environment for config, plus a timeout and the 2,000,000 character cap while reading. State what happens with undecodable bytes (error exit 2, or replace). Update the brief's 'fixed argument list' wording to match.

**Priority:** Medium

**Disposition:** Done

## G-19: A lone surrogate in JSON can turn a valid request into a 500

**Description:** Section 4.4 requires UTF-8 bodies. A JSON escape such as `\ud800` is valid JSON and is accepted by the parser, but is not a valid Unicode character and cannot be written back as UTF-8. `text`, `evidence` or `subject` that contain it can fail at encoding time.

**Why it matters:** The result is a `500 internal_error` for a request that passed all documented checks. The spec's error table promises that bad input gives 4xx.

**Recommended action:** Add a field rule that strings must contain only valid Unicode scalar values, and return `422 invalid_request` for lone surrogates. Decide the same for NUL and other control characters in all four fields.

**Priority:** Medium

**Disposition:** Done

## G-20: The content of `evidence` is not defined for each kind and verdict

**Description:** Section 7.2 says `evidence` is 'a short quote ... such as the `diff --git` line, the test summary line or the shell log line' and 'null when there is nothing to quote'. The spec does not say what is quoted for each kind and verdict. In the example, a `verified` no_changes_to has `null`. It also does not say if the 500 character limit includes the `...`, or what happens with multi-line quotes.

**Why it matters:** Consumers (editors, dashboards) will show this field. Without rules, different implementations give different content, and tests cannot check it.

**Recommended action:** Add a table: kind and verdict, to the quoted text (for example the first matching `diff --git` line; the test summary line; the matched log line; `null` for missing evidence). State that the 500 characters include the `...`, and that quotes are one line only.

**Priority:** Medium

**Disposition:** Done

## G-21: The spec's definition of `unproven` omits one reason in the brief

**Description:** The brief says `unproven` also covers a claim that 'is a kind the tool cannot check'. Section 2 says only 'missing, or cannot be read'. The spec never creates such claims, because unrecognised sentences are ignored.

**Why it matters:** A reader comparing the two documents sees a mismatch.

**Recommended action:** Add a short note that kinds the tool cannot check are never turned into claims in version 1, so this case does not occur.

**Priority:** Low

**Disposition:** Defer

## G-22: `subject` mixes three meanings in one string field

**Description:** `subject` is a path, a command, or a test count written as a string such as `"42"`, or `null`. This is spec decision 7.

**Why it matters:** Consumers must look at `kind` before they can use it, and must parse the count from text.

**Recommended action:** Keep as is for simplicity, but state it in the field table with a per-kind table. Revisit the typed count in a later version.

**Priority:** Low

**Disposition:** Defer

## G-23: `checked_against` is an array but every kind has one entry

**Description:** `GET /v1/claim-kinds` returns `checked_against` as an array of strings. All six kinds list exactly one field. The field is not in the brief.

**Why it matters:** A small extra shape that adds no information in version 1.

**Recommended action:** Keep as is, or make it a single string. If kept, say that the array is for future use.

**Priority:** Low

**Disposition:** Defer

## G-24: Repeated claims are not de-duplicated, and this is not stated

**Description:** If the same path or command is claimed twice, or the same sentence appears twice, section 6.2 gives two claims. This is not said.

**Why it matters:** Counts in `verdict_counts` can look inflated and surprise readers.

**Recommended action:** State that repeats are not merged, or define a merge rule.

**Priority:** Low

**Disposition:** Defer

## G-25: Summary formatting is not covered (markdown, code blocks, unbalanced backticks)

**Description:** Section 6.1 removes `-`, `*`, `1.` and `1)` list markers. It does not mention `+`, bullet characters, `#` headings, `>` quotes, `**bold**`, checkboxes (`- [x]`) or fenced code blocks. 'Text inside backticks is never split' also conflicts with 'split at line breaks' for multi-line fences, and an unbalanced backtick has no rule.

**Why it matters:** Agent summaries are usually markdown. Odd handling may merge or lose sentences.

**Recommended action:** Add rules for the common markdown forms and for unbalanced backticks (for example treat as plain text).

**Priority:** Low

**Disposition:** Defer

## G-26: Stated test counts are only partly defined

**Description:** A stated count must equal the passed count. 'The 5 new tests pass' with 42 passed gives `false`. Number formats such as `1,000` or `forty-two` are not covered. Output with more than one run (a failed run, then a passed run) is added together.

**Why it matters:** Honest scoped statements can become `false`.

**Recommended action:** Say that a count with qualifiers such as 'new' or 'in FILE' is not a tests_pass claim, list the accepted number formats, and state the rule for repeated runs.

**Priority:** Low

**Disposition:** Defer

## G-27: Shell log line format has small gaps

**Description:** Section 6.4 allows a `$ ` prefix and a `[exit=N] ` prefix but not the order when both appear. It does not say if N may be negative or above 255, if a tab counts as whitespace, or what happens to a malformed `[exit=x]` line. The `[exit=N]` form is the spec's own choice (brief: 'optionally with their exit codes') and real shell logs do not use it.

**Why it matters:** Clients cannot be sure how to format logs, and the same log may parse differently.

**Recommended action:** State the order and ranges, say that a malformed prefix is kept as part of the command text, and describe the format as the spec's own convention in the field table.

**Priority:** Low

**Disposition:** Defer

## G-28: Token edge cases are not covered

**Description:** Not stated: whether a token with leading or trailing whitespace (for example a trailing newline from a file) is trimmed; whether an empty `Bearer` value is malformed; what happens with two `Authorization` headers; a minimum token length; non-ASCII tokens (constant time compare needs bytes).

**Why it matters:** Small differences may lock users out or accept a very weak token.

**Recommended action:** Add a short rule list: no trimming of the environment value except as stated, one header only, tokens compared as UTF-8 bytes. State if a minimum length is recommended.

**Priority:** Low

**Disposition:** Defer

## G-29: The check for loopback hosts covers only a short list

**Description:** Section 8.3 names `127.0.0.0/8`, `::1` and `localhost`. It does not say what happens with `::ffff:127.0.0.1`, `127.1`, `LOCALHOST`, an empty host, or a hostname that resolves to a non-loopback address.

**Why it matters:** The check is the main safety rule for not exposing the server without a token.

**Recommended action:** Say that the host must be an IP literal or the name `localhost` (case-insensitive) to count as loopback, and every other value needs a token.

**Priority:** Low

**Disposition:** Defer

## G-30: Some 400, 415 and charset rules are unclear

**Description:** A JSON body that is valid but is an array or `null` gets `invalid_json` (400), though the brief says wrong-type errors are 422. Duplicate keys in an object (last one wins?) are not covered. A `charset` that is not UTF-8 is not covered. Whether `application/JSON` matches is not stated.

**Why it matters:** Clients cannot predict the code and message for these inputs.

**Recommended action:** State: non-object JSON gives 422 (or keep 400 and rename the code); duplicate keys are rejected or last wins; any charset other than utf-8 gives 415; media type matching is case-insensitive.

**Priority:** Low

**Disposition:** Defer

## G-31: Framework-level behaviour can break the 'one error shape' promise

**Description:** Section 4.6 says every error uses one shape. FastAPI redirects `/v1/receipts/` (trailing slash) with 307, and uvicorn sends plain-text errors for broken HTTP requests or oversize headers. HEAD is described as allowed for GET routes, while the 405 text says 'any method other than GET'.

**Why it matters:** Clients may see non-JSON replies, and the promise 'every error, on every endpoint' is stronger than what is built.

**Recommended action:** State that trailing slashes give 404 (turn redirects off), and that errors raised before the app runs (malformed HTTP) are outside the shape. Reword HEAD handling in 5.1 and 5.2.

**Priority:** Low

**Disposition:** Defer

## G-32: Inconsistent order between 'every /v1/ request needs a token' and the order of checks

**Description:** Section 4.3 says every request under `/v1/` needs the token when it is set. Section 4.7 says the route and method check comes before authentication. So `GET /v1/anything` without a token gets 404 (and wrong method gets 405), not 401.

**Why it matters:** Unauthenticated callers can learn which routes and methods exist. Also the two sections disagree.

**Recommended action:** Choose one: authentication first for every `/v1/` path (even unknown ones), or state that 404 and 405 come first and update section 4.3.

**Priority:** Low

**Disposition:** Defer

## G-33: No stated rule for what the server logs

**Description:** The spec says 500 details 'go to the server log' and that the token is never logged, but not what else is logged. Diffs and test output often hold secrets.

**Why it matters:** Request bodies in logs, or in traceback messages, could leak secrets.

**Recommended action:** Add a rule that request bodies, summaries and evidence are never logged, and error logs hold only the receipt id, status and error type.

**Priority:** Low

**Disposition:** Defer

## G-34: Combined size and escaping limits are unclear

**Description:** Three evidence fields at 2,000,000 characters plus a summary can reach about 6,000,000 characters, which is above the 5 MB body cap. JSON escaping (`\n`, `\"`, `\uXXXX`) and multi-byte text make the body bigger than the character count.

**Why it matters:** Clients may think they can send full-size fields and get an unexpected 413.

**Recommended action:** Add a note that the body cap can be reached before the field caps, and that the body size counts escaped bytes.

**Priority:** Low

**Disposition:** Defer

## G-35: The meaning of `overall: pass` should be stated more clearly

**Description:** `pass` is given when no claim is `false`. That includes receipts where every claim is `unproven` and receipts with no claims at all (decision 15). This follows the brief.

**Why it matters:** Users in CI may read `pass` as 'the summary is true'. The spec does not warn them.

**Recommended action:** Add one sentence in section 2 and in the CLI exit code table that `pass` and exit code 0 do not mean the claims were proven.

**Priority:** Low

**Disposition:** Defer

## G-36: Minor CLI and serve behaviours are not specified

**Description:** Not stated: the layout of the text output without `--json`; what `agent-receipts` with no subcommand does; whether argparse abbreviations such as `--sum` are accepted; the exit code on SIGTERM; reading very large files (the length check happens after reading?); whether the summary can be read from standard input (open question 5).

**Why it matters:** Scripts and CI jobs depend on these small details.

**Recommended action:** Define the text output columns or say it is not stable. State exit code 2 and a help message for no subcommand, disable abbreviations, state SIGTERM handling like Ctrl+C, and check file size before reading.

**Priority:** Low

**Disposition:** Defer

## G-37: Some open questions are already decided in the spec or the brief

**Description:** Section 9.2 asks about `ignored_sentences` as a list (the brief says a count), about OpenAPI (section 4.2 and decision 17 already turn it off), and about untracked files in `--git` (the brief fixes the command).

**Why it matters:** Mixed signals about what is settled.

**Recommended action:** Remove or reword these as 'out of scope for version 1', and keep only real open points.

**Priority:** Low

**Disposition:** Defer

## G-38: Whitespace in the summary rule is not defined

**Description:** Decision 4 rejects a summary with only whitespace. It does not say which characters count (ASCII only, Unicode spaces, zero-width characters, non-breaking space).

**Why it matters:** A summary made of zero-width characters would pass the check.

**Recommended action:** State the definition, for example Python `str.isspace()` after removing zero-width characters, or Unicode White_Space only.

**Priority:** Low

**Disposition:** Defer

## Questions for the author

These could not be asked during the review.

1. Is it acceptable that a `tests_pass` claim is `verified` when tests were skipped (G-11)? The brief lists skipped tests as a common problem but does not say how to score them.
2. Should an unreadable diff make diff-based claims `unproven` (G-04)? This review assumes yes, because the brief says missing or undecidable evidence is `unproven`.
3. May the fixed `git diff HEAD` command get extra safety flags (G-18)? The brief says 'fixed argument list' but does not list the arguments.
4. Should the spec cap the number of claims per receipt (G-05)? The brief is silent on output size.

## Summary table

| ID | Gap or opportunity | Priority | Disposition |
| --- | --- | --- | --- |
| G-01 | Claim matching rules are given only as examples | High | Done |
| G-02 | Negation, tense and mood are only handled for no_changes_to | High | Done |
| G-03 | Test runner parsing is not defined, and the rule cannot work for go test | High | Done |
| G-04 | Unparseable or garbage diff text gives verified or false results instead of unproven | High | Done |
| G-05 | No limit on the number of claims or on the size of response text | High | Done |
| G-06 | Suffix path matching can give wrong verified and false results | Medium | Done |
| G-07 | The word 'path' and the word 'command' are matched too loosely | Medium | Done |
| G-08 | The sentence 'I removed the unused helper in utils.py' (the brief's own example) has no defined result | Medium | Done |
| G-09 | Diff parsing rules are missing | Medium | Done |
| G-10 | Command matching in the shell log is too strict for real logs | Medium | Done |
| G-11 | Skipped tests are verified silently, and the count is not machine readable | Medium | Done |
| G-12 | Meaning of an empty string is defined only for diff | Medium | Done |
| G-13 | No bound on the work done per request | Medium | Done |
| G-14 | How the 5 MB limit is enforced is not stated | Medium | Done |
| G-15 | 'Browser pages on other origins cannot call the API' is not accurate | Medium | Done |
| G-16 | Error messages may echo input, against the stated promise | Medium | Done |
| G-17 | CLI --git limits are documented only as an open question | Medium | Done |
| G-18 | The git invocation is 'fixed' but its output still depends on the user's git configuration | Medium | Done |
| G-19 | A lone surrogate in JSON can turn a valid request into a 500 | Medium | Done |
| G-20 | The content of `evidence` is not defined for each kind and verdict | Medium | Done |
| G-21 | The spec's definition of `unproven` omits one reason in the brief | Low | Defer |
| G-22 | `subject` mixes three meanings in one string field | Low | Defer |
| G-23 | `checked_against` is an array but every kind has one entry | Low | Defer |
| G-24 | Repeated claims are not de-duplicated, and this is not stated | Low | Defer |
| G-25 | Summary formatting is not covered (markdown, code blocks, unbalanced backticks) | Low | Defer |
| G-26 | Stated test counts are only partly defined | Low | Defer |
| G-27 | Shell log line format has small gaps | Low | Defer |
| G-28 | Token edge cases are not covered | Low | Defer |
| G-29 | The check for loopback hosts covers only a short list | Low | Defer |
| G-30 | Some 400, 415 and charset rules are unclear | Low | Defer |
| G-31 | Framework-level behaviour can break the 'one error shape' promise | Low | Defer |
| G-32 | Inconsistent order between 'every /v1/ request needs a token' and the order of checks | Low | Defer |
| G-33 | No stated rule for what the server logs | Low | Defer |
| G-34 | Combined size and escaping limits are unclear | Low | Defer |
| G-35 | The meaning of `overall: pass` should be stated more clearly | Low | Defer |
| G-36 | Minor CLI and serve behaviours are not specified | Low | Defer |
| G-37 | Some open questions are already decided in the spec or the brief | Low | Defer |
| G-38 | Whitespace in the summary rule is not defined | Low | Defer |
