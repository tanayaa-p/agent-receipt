# Agent Receipts: functional specification gaps and opportunities

Reviewed file: `docs/agent_receipts.funcspecs.md`
Checked against: `docs/agent_receipts.apispecs.md`, `docs/agent_receipts.typespec.tsp` and `docs/design-brief.md`
Scope: whether the functional spec is a true and complete reflection of the planned version 1 design. Nothing here asks for new design.

## How to read this document

- Each item says what the gap is, why it matters, what to do, its priority and its disposition.
- Disposition follows one rule: High and Medium are `Address`. Low is `Defer`.
- `Done` marks an `Address` item that has been applied to the functional spec.
- Items are numbered in priority order, High first.

## Checks that came up clean

- Purpose, verdict names and the pass or fail rule (sections 1 and 8.4) match the API spec.
- The six claim kinds, their order and the evidence each is checked against match.
- Sentence splitting (5.3) matches API section 6.1.
- The modal, conditional and negation rules (5.4) match API section 6.2.2.
- The verdict table (7.3) matches API section 6.3, including the order of checks for "tests pass".
- Bare name matching and the "no changes to" folder rule (7.4) match.
- Skipped test rules (7.6) match.
- Receipt and claim contents (8.2 and 8.3), length limits and the `...` rule match API section 7.
- The evidence quote table (8.5) matches API section 6.7.
- Exit results (9.5), refusal codes (10.5), size limits (10.4 and 13.1) and the 200 claim limit match.
- The token rules (11.2) match: empty counts as not set, exact match, health stays open, refusal to bind to a non-loopback host.
- The functional block diagram is valid Mermaid. The syntax was checked by reading only, because no Mermaid tool is installed here.
- The spec stays at a functional level. It names no framework, library, thread model or regular expressions.

---

## Gaps and opportunities

### 1. Diff path prefixes are not documented

- **Description:** Section 6.3 only says the diff is "the normal output of a git diff style command". The API spec (6.5) says only the `a/` and `b/` prefixes are removed. Other prefixes (`i/`, `w/`, `c/`, `o/`) and diffs made with no prefix are not adjusted. A path with a folder, such as `src/api.py`, must match exactly. So a diff made with `diff.mnemonicPrefix` or `--no-prefix` turns file claims about folder paths into false verdicts. Only the `--git` option fixes the prefixes.
- **Why it matters:** Users are told to pass their own diff for committed work (section 9.4). A diff in the wrong prefix style gives wrong false verdicts and a failed receipt, with no warning.
- **Recommended action:** In section 6.3, state that a saved diff must use the standard `a/` and `b/` prefixes. State that other prefixes are not removed and make claims about files in folders false. Repeat the rule in section 14.
- **Priority:** High
- **Disposition:** Done

### 2. Command matching is a closed list and quotes are not understood

- **Description:** Section 6.5 says leading helpers "such as" `sudo`, `env`, `time`, `nohup`, `python -m` and `FOO=1` are skipped. The API spec (6.4) makes this list closed. Other wrappers (for example `npx`, `uv run`, `poetry run`, `bash -c "..."`) are not skipped. Quotes are not understood, so a line is split at `&&`, `||`, `;` and `|` even inside quotes. The funcspec does not say this, and 7.5 does not say a command run through another wrapper is not found.
- **Why it matters:** "I ran pytest" is false when the log only shows `poetry run pytest`. A wrongly false verdict fails the check. Users cannot predict this from the spec. The "such as" wording suggests an open list.
- **Recommended action:** Say the helper list is complete. Add to sections 7.5 and 14 that commands run through other wrappers or inside quoted text are not matched, so the claim is false. Say that a command named only inside quoted text can match by mistake.
- **Priority:** Medium
- **Disposition:** Done

### 3. How test outcomes are counted is not documented

- **Description:** Section 6.4 says the tool takes passed, failed, errored and skipped counts. It does not say how each tool's outcomes map to them (API 6.6). Examples:
  - pytest: `xpassed` counts as passed. `xfailed` counts as skipped. `deselected` is ignored. `no tests ran` means 0 passed.
  - jest: failed test suites count as errors. `todo` counts as skipped.
  - vitest: failed test files count as errors. `todo` counts as skipped.
  - go test: a failed package with no failed test line counts as one error.
  - cargo test: `ignored` counts as skipped.
- **Why it matters:** These mappings decide the verdict. A jest run with all tests passed but one suite that failed to load makes "all tests pass" false. A cargo run with ignored tests makes "all tests pass" unproven. A user cannot explain these results from the funcspec.
- **Recommended action:** Add a short table in 6.4 with the mapping per tool, in plain words. Keep the API spec as the full source.
- **Priority:** Medium
- **Disposition:** Done

### 4. "Evidence that is not needed has no effect" is not fully accurate

- **Description:** Section 12.1 says evidence not needed by any claim has no effect. In the design every supplied item is still checked against the size and character rules (API 5.3, 4.4). Too long or invalid text is refused even if no claim needs it. In the command line check, `--git` still runs and can end with exit result 2 (not a git project, no commits, timeout) even when the summary has no file claims.
- **Why it matters:** A user may think an unused item cannot cause a refusal. A CI step can fail with exit 2 for evidence that no claim uses.
- **Recommended action:** Change the sentence to say unused evidence does not change any verdict, but it is still checked against the input rules and can still cause a refusal or exit result 2.
- **Priority:** Medium
- **Disposition:** Done

### 5. Trigger wording for "tests pass" and "no changes to" is only partly described

- **Description:** Section 5.7 gives short examples. The API spec (6.2.5) is stricter:
  - "Tests pass" needs `test` or `tests` followed by `pass`, `passes`, `passed` or `passing`, with at most 3 words between them. This 3 word limit is not in the funcspec.
  - "No changes to" accepts only `did not`, `didn't`, `have not`, `haven't`, `has not`, `hasn't`, directly followed by `touch`, `change`, `modify` or `edit`. Other verbs ("did not alter x.py") give no claim.
  - The "left ... " form must end with `unchanged`, `untouched` or `alone`.
  - "Did not delete old.py" and "did not add b.py" give no claim. This appears only in the API spec.
- **Why it matters:** Users read the funcspec to learn which sentences are recognised. Close variations give no claim and nothing is reported. This is the most common reason a true statement is left out.
- **Recommended action:** Add these limits to 5.7 and add two examples ("did not delete old.py" gives no claim, "did not alter x.py" gives no claim).
- **Priority:** Medium
- **Disposition:** Done

### 6. Path clean-up before matching is not described

- **Description:** The API spec (6.2.3) removes surrounding backticks, quotes and brackets and trailing punctuation from a word. It then removes a leading `./` and changes every `\` to `/`. The funcspec (5.5) does not mention this. Matching and the receipt subject use the cleaned path.
- **Why it matters:** `(src/api.py)`, `./src/api.py` and `src\api.py` all become `src/api.py`. Without this rule the user cannot tell why these forms match, or why the subject in the receipt differs from the summary text.
- **Recommended action:** Add a bullet to 5.5 describing the clean-up, with one example.
- **Priority:** Medium
- **Disposition:** Done

### 7. Section 9.3 applies service rules to the command line too broadly

- **Description:** Section 9.3 says "the same size and content rules apply as for the local service (section 10.4)". Section 10.4 includes the 5 MB request cap and the "allowed items only" rule. These make no sense for files and are not in the API CLI section (8.2). The API CLI rules are per file: the summary follows the API summary rules, and each evidence file is at most 2,000,000 characters. The funcspec also says files must be "readable plain text". The API says files are read as UTF-8 and a file that cannot be decoded is bad input (exit 2). This differs from `--git` output, where bad bytes are replaced.
- **Why it matters:** The three evidence items at their limits plus the summary can be about 6 million characters, so the 5 MB cap would matter if it applied. Users also need to know that a Latin-1 diff file stops the check, while the same bytes from `--git` do not.
- **Recommended action:** Replace the cross reference with a short list of the rules that really apply to files. State that files must be UTF-8 and that invalid files cause exit result 2.
- **Priority:** Medium
- **Disposition:** Done

### 8. The host check also covers the health check

- **Description:** Section 10.3 says the health check is "always open, even with a token set". Section 11.2 describes the host check but does not say it applies to every function. In the API spec (4.5, 5.1), when no token is set the host check applies to `/health` too. A missing host name is refused. The port is ignored and letter case does not matter. When a token is set, the host check is not made at all.
- **Why it matters:** A monitor or container health probe that reaches the service by another host name gets `invalid_host` instead of "ok" when no token is set. "Always open" is misleading for that case.
- **Recommended action:** In 10.3 change the health check row to "does not need the token". In 11.2 state that the host check applies to all three functions when no token is set, and list the rules for the name check.
- **Priority:** Medium
- **Disposition:** Done

### 9. The meaning of "unproven" in the verdict table is narrow

- **Description:** Section 1 defines unproven as "the evidence needed to decide is missing or cannot be read". In the design it is also used when the evidence is there but cannot give one answer: mixed matches for a bare file name, output from more than one test tool, skipped tests with no stated number, a go test run without a passed count, and paths outside the project. Section 7.3 lists these correctly.
- **Why it matters:** The verdict table is the first thing a reader sees. They may think unproven always means "give me more evidence". It sometimes means "the evidence is unclear".
- **Recommended action:** Extend the sentence to: "the evidence is missing, cannot be read, or does not give one clear answer". Point to section 7.3.
- **Priority:** Low
- **Disposition:** Defer

### 10. Starting the service: what counts as local, and what happens on refusal

- **Description:** Section 10.2 says the service refuses to start on an address "that other machines can reach". The API spec (8.3) lists exactly what is local: all of `127.0.0.0/8`, `::1` and `localhost`. `0.0.0.0` and `::` are not local. A refused start prints an error and ends with exit result 2. A stop with Ctrl+C ends with exit result 0. None of these exit results appear in the funcspec.
- **Why it matters:** People start the service with `0.0.0.0` in containers. They need to know it needs a token. Scripts that start the service need the exit results.
- **Recommended action:** Add the local address list and the two exit results to 10.2.
- **Priority:** Low
- **Disposition:** Defer

### 11. How callers talk to the service is not described

- **Description:** Section 10.3 describes "functions" without saying how to call them. A caller needs to know that the check is a JSON request that must be marked as JSON, that the token is sent as a bearer credential, that the claim kinds and health functions only read, and that the refusal codes come with fixed HTTP statuses (400, 401, 404, 405, 413, 415, 421, 422, 500). The funcspec avoids this on purpose to stay functional. The cost is that integrators must read the API spec for every detail.
- **Why it matters:** Section 13 is meant to give inputs and outputs. It does not name the way the access token is sent.
- **Recommended action:** Add one short paragraph or table in 10.3 or 13 that points to the API spec for paths, headers and status codes, and names the bearer way of sending the token in 11.2. Keep it brief to protect the functional tone.
- **Priority:** Low
- **Disposition:** Defer

### 12. No timeout for slow requests, and the service stays available while a check runs

- **Description:** The API spec (4.4, 6.8) says version 1 adds no read timeout for slow or stalled bodies, and that a proxy should set timeouts when used across a network. It also says a running check does not block the health check or other requests. The funcspec says "no time-limit refusal" for processing but says nothing on slow bodies or on responsiveness.
- **Why it matters:** An operator should know that slow clients are not cut off by the tool. Users of the health check should know it still answers during a large check.
- **Recommended action:** Add two lines to section 14 under "Operation".
- **Priority:** Low
- **Disposition:** Defer

### 13. The `--git` warning does not cover every misleading case

- **Description:** Section 9.4 documents that committed changes make "file changed", "file added" and "file deleted" claims false, and may make "no changes to" verified. The reason note is added only to false claims of the first three kinds. A verified "no changes to" that is wrong because the change was committed, or an untracked file, gets no note. The funcspec lists the first part but does not say there is no warning for it.
- **Why it matters:** This is the one place a wrong "verified" can come from the way the evidence was collected. Users should know no note will warn them.
- **Recommended action:** Add one sentence to 9.4 that "no changes to" results get no note and should not be trusted when the agent committed its work.
- **Priority:** Low
- **Disposition:** Defer

### 14. Details of diff recognition are missing

- **Description:** Section 6.3 does not say that:
  - a plain unified diff without `diff --git` lines is accepted,
  - combined diffs count as changed,
  - text before the first file entry is ignored,
  - quoted names with special characters are decoded.
  
  It does say a non-empty diff with no file entry is unreadable (6.2).
- **Why it matters:** These explain why some hand-made diffs work and others give unproven. They are not needed for most users.
- **Recommended action:** Add two or three short bullets to 6.3.
- **Priority:** Low
- **Disposition:** Defer

### 15. go test without verbose does not report skipped tests

- **Description:** Section 6.4 says a "tests pass" claim with no number is verified when go test runs without verbose and has no failure. The API spec (6.6) adds that skipped tests are not reported in this mode, so a skip cannot lower the result. The funcspec does not say so, and it does not give the rule that at least one passing package line is needed.
- **Why it matters:** "All tests pass" is verified even if tests were skipped. This is the opposite of the skipped test rule in 7.6.
- **Recommended action:** Add one sentence to 6.4 and to section 14 that go test needs verbose output for a full check.
- **Priority:** Low
- **Disposition:** Defer

### 16. Rules for how a trigger reaches a file or command are only summarised

- **Description:** The API spec (6.2.6) says each trigger's reach ends at the next trigger, and a list continues only over `,`, `and`, `or`, `, and`, `, or`. Any other word ends the list. Trigger matching ignores letter case, and paths and commands keep their case. A command without backticks must be the very next word. The funcspec (5.7) gives only the 8 word limit and a list example.
- **Why it matters:** "Updated a.py plus b.py" gives a claim for `a.py` only. Users cannot learn this from the funcspec.
- **Recommended action:** Add three bullets to 5.7 and refer to the API spec for the full list.
- **Priority:** Low
- **Disposition:** Defer

### 17. Order of checks decides which refusal is returned

- **Description:** Section 10.5 says the API spec gives the order of checks for `invalid_request`. The order across all refusals (host, route and method, token, size, content type, JSON, field rules, claim limit) is not shown. For example, a bad route with a non-local host name and no token gives `invalid_host`, not `not_found`. A wrong token with a too large body gives `unauthorized`, not `payload_too_large`.
- **Why it matters:** People writing clients or tests see only one refusal when several apply.
- **Recommended action:** Add the order as one line in 10.5.
- **Priority:** Low
- **Disposition:** Defer

### 18. The `--help` command is not mentioned

- **Description:** The API spec (8.1) lists `agent-receipts --help` as a command. The funcspec describes the check and the service only.
- **Why it matters:** Small. A reader may think there are only two commands.
- **Recommended action:** Add one line to section 9 or 3.
- **Priority:** Low
- **Disposition:** Defer

### 19. The block diagram leaves out some functions and a business rule

- **Description:** The diagram is valid and shows the four inputs, both ways in, access protection and the five core steps. It does not show:
  - the health check and the claim kinds list (both are service functions),
  - refusals, which leave the service without a receipt,
  - the 200 claim limit, which is checked after claims are found, so it sits between steps C and R and not inside the "Input rules" box,
  - that `--git` can fail and end the command line check with exit result 2.
  
  Access protection is also inside the "Ways in" group although it is not a way in.
- **Why it matters:** The diagram is meant to cover all major functional areas. A reader sees seven capabilities in the text but only five of them in the picture.
- **Recommended action:** Add a "claim kinds and health" box to the service, a "refusal" output from the input rules and the claim limit, and move access protection out of the "Ways in" group.
- **Priority:** Low
- **Disposition:** Defer

### 20. Open question 7 is not from the design

- **Description:** Section 15 says six questions come from the API spec and one was raised while writing the funcspec (an option for CI to fail when nothing is proven). The funcspec is meant to describe only the specified design.
- **Why it matters:** An extra question in the spec suggests a feature that the design does not have. It is clearly labelled, so the harm is small.
- **Recommended action:** Move question 7 to the project notes, or keep it with a note that it is a proposal for later and not part of version 1.
- **Priority:** Low
- **Disposition:** Defer

---

## Questions for the user

1. When a claimed command in backticks holds `&&`, `;` or `|` (for example ``ran `cd app && npm test` ``), the API spec says the claimed command is prepared like a log line. It does not say how a multi-part claimed command is matched. Should the funcspec state a rule once the API spec does?
2. For "tests pass" claims that are false only because the stated number differs from the passed number, the API spec says the evidence quote is the first line that shows a failure, error or 0 passed. No such line exists in this case. Which line should be quoted? The funcspec copies the gap.
3. Should the funcspec list the HTTP status codes next to the refusal codes (item 11), or stay free of them for tone?
4. Should the 5 MB cap be described as service only (as the API spec implies for the command line)?

## Summary table

| # | Item | Priority | Disposition |
| --- | --- | --- | --- |
| 1 | Diff path prefixes are not documented | High | Done |
| 2 | Command matching is a closed list and quotes are not understood | Medium | Done |
| 3 | How test outcomes are counted is not documented | Medium | Done |
| 4 | "Evidence that is not needed has no effect" is not fully accurate | Medium | Done |
| 5 | Trigger wording for "tests pass" and "no changes to" is partly described | Medium | Done |
| 6 | Path clean-up before matching is not described | Medium | Done |
| 7 | Section 9.3 applies service rules to the command line too broadly | Medium | Done |
| 8 | The host check also covers the health check | Medium | Done |
| 9 | The meaning of "unproven" in the verdict table is narrow | Low | Defer |
| 10 | Starting the service: what counts as local, and exit results | Low | Defer |
| 11 | How callers talk to the service is not described | Low | Defer |
| 12 | No timeout for slow requests; service stays available during a check | Low | Defer |
| 13 | The `--git` warning does not cover every misleading case | Low | Defer |
| 14 | Details of diff recognition are missing | Low | Defer |
| 15 | go test without verbose does not report skipped tests | Low | Defer |
| 16 | Rules for how a trigger reaches a file or command are summarised | Low | Defer |
| 17 | Order of checks decides which refusal is returned | Low | Defer |
| 18 | The `--help` command is not mentioned | Low | Defer |
| 19 | The block diagram leaves out some functions and a business rule | Low | Defer |
| 20 | Open question 7 is not from the design | Low | Defer |

Counts: High 1, Medium 7, Low 12. Total 20.
