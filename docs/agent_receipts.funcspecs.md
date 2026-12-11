# Agent Receipts: functional specification (version 1)

This document describes what Agent Receipts version 1 does, from the point of
view of the people who use it. It does not describe how it is built.

There is no existing system yet. No code has been written. Everything here
describes the planned version 1, as defined by:

- `docs/design-brief.md` (the design brief)
- `docs/agent_receipts.apispecs.md` (the API spec)
- `docs/agent_receipts.typespec.tsp` (the TypeSpec description)

Where this document and the API spec seem to differ, the API spec wins.

## Contents

1. [Purpose and problem](#1-purpose-and-problem)
2. [Key terms](#2-key-terms)
3. [Who uses it and how](#3-who-uses-it-and-how)
4. [Functional block diagram](#4-functional-block-diagram)
5. [Capability 1: Reading the summary into claims](#5-capability-1-reading-the-summary-into-claims)
6. [Capability 2: Reading the evidence](#6-capability-2-reading-the-evidence)
7. [Capability 3: Checking each claim](#7-capability-3-checking-each-claim)
8. [Capability 4: Producing the receipt](#8-capability-4-producing-the-receipt)
9. [Capability 5: Command line check](#9-capability-5-command-line-check)
10. [Capability 6: Local service for other tools](#10-capability-6-local-service-for-other-tools)
11. [Capability 7: Access protection](#11-capability-7-access-protection)
12. [How the functional areas relate](#12-how-the-functional-areas-relate)
13. [Inputs and outputs in short](#13-inputs-and-outputs-in-short)
14. [Constraints and limitations](#14-constraints-and-limitations)
15. [Open questions](#15-open-questions)

---

## 1. Purpose and problem

**The problem.** Coding agents (such as Claude Code, Codex, Cursor and Aider)
end a task with a short summary, for example:

> Added input validation to src/api.py. All 42 tests pass. I removed the
> unused helper in utils.py.

People tend to trust this summary. It is often wrong: the tests were never
run, a file was not touched, or some tests failed or were skipped. Existing
tools look at the code. Nothing checks what the agent *said*.

**What Agent Receipts does.** It takes the agent's summary and the real
evidence of what happened:

- the list of file changes (a diff),
- the output of the test run,
- the log of commands the agent ran.

It finds the checkable statements ("claims") in the summary, checks each one
against the evidence, and gives back a **receipt**. The receipt marks every
claim as one of:

| Verdict | Meaning |
| --- | --- |
| Verified | The evidence supports the claim. |
| False | The evidence contradicts the claim. |
| Unproven | The evidence needed to decide is missing or cannot be read. |

The receipt also gives one overall result: **pass** when no claim is false,
and **fail** when at least one claim is false.

**Key qualities of version 1:**

- It works by fixed wording rules. It needs no AI model, no account key and no
  internet connection.
- It keeps nothing. Every check stands alone and no results are saved.
- It is careful. When it is not sure what a sentence means, it leaves the
  sentence out rather than risk a wrong verdict.
- The same input always gives the same claims and verdicts.

## 2. Key terms

| Term | Meaning |
| --- | --- |
| Summary | The agent's final message, as plain text. |
| Sentence | One piece of the summary after it is split up. |
| Claim | A checkable statement found in a sentence, such as "updated src/api.py". |
| Claim kind | The type of a claim. There are six (section 5.2). |
| Subject | What a claim is about: a file path, a command, or a stated number of tests. |
| Evidence | The diff, test output and command log given with the summary. |
| Not provided | A piece of evidence that was not given at all. |
| Provided but empty | A piece of evidence that was given but holds no text (or only spaces and blank lines). |
| Unreadable | A piece of evidence that holds text, but none of it is in a form the tool understands. |
| Verdict | The result for one claim: verified, false or unproven. |
| Receipt | The full result: every claim with its verdict, the counts, and the overall result. |
| Ignored sentence | A sentence that gave no claim. Ignored sentences are counted, not listed. |

## 3. Who uses it and how

| Who | Need | Way in |
| --- | --- | --- |
| A developer | Check an agent's summary on their own machine before trusting it. | Command line check (section 9). |
| A CI pipeline or an agent hook | Stop a build or a task when the agent's summary is false. | Command line check, using its exit result. |
| An editor, dashboard or hook written in another language | Get a receipt without running the command line tool. | Local service (section 10). |

Both ways in use the same checking rules, so the same input gives the same
receipt.

## 4. Functional block diagram

```mermaid
flowchart TD
    subgraph Inputs
        S[Agent summary]
        D[Diff: file changes]
        T[Test output]
        L[Command log]
    end

    subgraph WaysIn["Ways in"]
        CLI[Command line check<br/>local use and CI]
        SVC[Local service<br/>for other tools]
        AP[Access protection<br/>token, local-only, host check]
    end

    subgraph Core["Shared checking core"]
        V[Input rules<br/>sizes, required summary, allowed fields]
        C[Reading the summary into claims]
        E[Reading the evidence]
        K[Checking each claim]
        R[Producing the receipt<br/>verdicts, counts, overall pass or fail]
    end

    S --> CLI
    S --> SVC
    D --> CLI
    D --> SVC
    T --> CLI
    T --> SVC
    L --> CLI
    L --> SVC
    G[Local code folder<br/>uncommitted changes] -.->|optional, command line only| CLI

    SVC --> AP
    AP --> V
    CLI --> V
    V --> C
    V --> E
    C -->|claims with subjects| K
    E -->|changed files, test counts, commands run| K
    K -->|one verdict per claim| R

    R -->|printed receipt and exit result| CLI
    R -->|receipt reply| SVC
```

---

## 5. Capability 1: Reading the summary into claims

### 5.1 What it does

The tool reads the agent's summary, splits it into sentences, and finds the
claims in each sentence. Sentences with no claim are only counted.

### 5.2 The six claim kinds

| Claim kind | What the agent says | Example | Checked against |
| --- | --- | --- | --- |
| Tests pass | The tests passed, with or without a number. | "All 42 tests pass", "The tests pass" | Test output |
| File changed | A file was changed. | "Updated src/api.py" | Diff |
| File added | A new file was added. | "Created tests/test_api.py" | Diff |
| File deleted | A file was removed. | "Removed old.py" | Diff |
| Command run | A command was run. | "I ran `npm run lint`", "I ran pytest" | Command log |
| No changes to | A file was left alone. | "I did not touch config.yaml" | Diff |

This list is fixed for version 1 and can be read from the local service
(section 10.3).

### 5.3 Business rules: splitting into sentences

- A new sentence starts at each line break, and after `.`, `!` or `?` when a
  space or the end of the text follows. A dot inside a word, such as in
  `src/api.py`, does not split.
- Text inside backticks is never split.
- List markers at the start of a line (such as `-`, `*`, `1.`, `1)`) are
  removed.
- Empty pieces are dropped.

### 5.4 Business rules: sentences that give no claims

The tool is careful with uncertain or negative wording:

| If the sentence contains | Result | Example |
| --- | --- | --- |
| A word of possibility or intent: should, could, would, can, will, may, might, must, shall | No claims at all. | "Tests should pass now." |
| A condition word: if, unless | No claims at all. | "If you run `make`, it builds." |
| A negative word: not, never, cannot, unable, or any word ending in "n't" | Only "no changes to" claims. | "I did not touch config.yaml." gives a claim. "I did not run pytest." gives none. |

Words inside backticks are not checked for these rules.

Other rules:

- Instructions to the reader give no claim. "Run `npm test` to verify" is
  ignored. Only past-tense wording counts, such as "ran", "updated",
  "created", or "have run".
- These rules lean towards ignoring a sentence. For example, "I updated a.py
  so it can parse JSON" is ignored because of "can". A true statement that is
  ignored is safer than a wrong verdict.

### 5.5 Business rules: recognising files

A word counts as a file path only when its last part:

- ends in a known file extension (such as `.py`, `.js`, `.ts`, `.go`, `.md`,
  `.json`, `.yaml`; the full list is in the API spec, section 6.2.3), or
- is a dotfile name such as `.env` or `.gitignore`, or
- is one of the common names without an extension: Makefile, Dockerfile,
  LICENSE, README, Gemfile, Rakefile, Procfile, Jenkinsfile, Vagrantfile,
  CODEOWNERS (exact case), or
- is written in backticks and contains a `/`, such as `` `bin/run` ``.

Before a word is checked, it is cleaned up:

- Surrounding backticks, quotes and brackets are removed, then any trailing
  `.`, `,`, `;`, `:`, `!` or `?`.
- Once the word is known to be a path, a leading `./` is removed and every
  `\` is changed to `/`.

The cleaned path is used for matching and is shown as the claim's subject in
the receipt. For example, `(src/api.py)`, `./src/api.py` and `src\api.py` all
become `src/api.py`.

Not file paths: well-known product names such as Node.js or Vue.js, and words
such as "and/or", "I/O", "e.g." or "3.11". Paths with spaces in them are not
recognised. A path longer than 500 characters is not recognised.

A path that points outside the project (it starts with `/` or `~`, starts with
a drive letter such as `C:/`, or contains `..`) is an **outside path**. Its
claim is kept but is always unproven, because a diff only lists files inside
the project.

### 5.6 Business rules: recognising commands

- A command written in backticks is the whole text inside the backticks (at
  most 500 characters).
- A command written without backticks is only the one word right after "ran"
  (or similar). It must be a lowercase tool name such as `pytest`, and not a
  common word such as "the", "all" or "tests". So "I ran pytest" gives a
  claim, but "I ran the tests" gives none.

### 5.7 Business rules: linking wording to files and commands

- Trigger words are fixed per kind (full list in the API spec, section 6.2.5),
  for example "updated", "modified", "fixed" for file changed; "added",
  "created", "new file" for file added; "removed", "deleted" for file deleted;
  "ran", "executed", "have run" for command run; "did not touch", "no changes
  to", "left ... unchanged" for no changes to; and "tests ... pass" for tests
  pass.
- "Tests pass" needs the word "test" or "tests" followed by "pass",
  "passes", "passed" or "passing", with at most 3 words between them. "Tests
  pass" and "all 42 tests have now passed" give a claim; a longer gap gives
  none.
- "No changes to" is recognised only in these forms:
  - "did not", "didn't", "have not", "haven't", "has not" or "hasn't",
    directly followed by "touch", "change", "modify" or "edit";
  - "no changes to";
  - "left", directly followed by the files and then "unchanged",
    "untouched" or "alone".

  Other verbs give no claim. "I did not alter x.py" gives no claim. Because
  of the negation rule (5.4), "I did not delete old.py" and "I did not add
  b.py" also give no claim.
- At most 8 words may sit between the trigger word and the first file or
  command.
- Several files or commands in a list ("a.py, b.py and c.py") each give their
  own claim.
- "Added ... to", "removed ... from" and similar (with to, in, into, inside,
  within or from before the file) mean the file was **changed**, not added or
  deleted. "I removed the unused helper in utils.py" is a "file changed" claim
  for `utils.py`.
- One sentence can give several claims, but at most one "tests pass" claim.
- A stated test count is a whole number in digits directly before "test" or
  "tests" ("All 42 tests pass"). It becomes the claim's subject.
- Claims are numbered from 0 in the order they appear in the summary.

### 5.8 Examples

| Sentence | Claims |
| --- | --- |
| Added input validation to src/api.py. | File changed: src/api.py |
| Created a.py and updated b.py. | File added: a.py; File changed: b.py |
| Removed old.py. | File deleted: old.py |
| All 42 tests pass. | Tests pass: 42 |
| I ran pytest and all tests pass. | Command run: pytest; Tests pass (no number) |
| I left settings.py and .env unchanged. | No changes to: settings.py, .env |
| I updated a.py and did not touch b.py. | No changes to: b.py only (because of "not") |
| I ran the tests. | None |
| I did not delete old.py. | None |
| I did not alter x.py. | None |
| Run `npm test` to verify. | None |
| Updated /etc/app.conf. | File changed: /etc/app.conf (always unproven) |

The full list of examples is in the API spec, section 6.2.7.

---

## 6. Capability 2: Reading the evidence

### 6.1 What it does

The tool reads each piece of evidence once and turns it into simple facts:
which files changed and how, how many tests passed, failed, errored or were
skipped, and which commands were run.

### 6.2 Missing, empty and unreadable evidence

All evidence is optional. How the tool treats each piece depends on whether
it was given:

| Evidence | Not provided | Provided but empty | Unreadable |
| --- | --- | --- | --- |
| Diff | Its claims are unproven. | Means "no files changed": changed, added and deleted claims are false; "no changes to" claims are verified. | No file entries found: all its claims are unproven. |
| Test output | Its claims are unproven. | Its claims are unproven. | No known test summary line: its claims are unproven. |
| Command log | Its claims are unproven. | Its claims are unproven. | Only blank or comment lines: its claims are unproven. |

**Business rule for callers:** if you do not have a piece of evidence, leave
it out. Only send an empty diff when you know that no files changed.

Unreadable evidence never causes the check to be refused. Claims that need it
simply become unproven.

### 6.3 Reading the diff

- The diff is the normal output of a "git diff" style command.
- File paths in the diff must use the standard `a/` (old file) and `b/` (new
  file) prefixes. Only these two prefixes are removed before matching. Other
  prefixes (such as `i/`, `w/`, `c/` or `o/`, made by the mnemonic prefix
  setting) and diffs made with no prefix are not adjusted. In such a diff, a
  claimed path with a folder, such as `src/api.py`, does not match, so claims
  about files in folders become false. The `--git` option always uses the
  standard prefixes (section 9.4).
- Each file in the diff gets one state: **changed**, **added** or
  **deleted**.
- A renamed file counts as the old name deleted and the new name added. A
  copied file counts as the new name added. A change to file permissions only,
  or to a binary file, counts as changed.
- If the same file appears more than once, the last entry counts.

### 6.4 Reading the test output

The tool recognises the summary lines of five test tools: pytest, jest,
vitest, go test and cargo test. Colour codes in the output are ignored.

- From these lines it takes counts of passed, failed, errored and skipped
  tests. Counts from several lines of the same tool are added together.
- Each tool reports its results in its own words. They are counted as
  follows (the API spec, section 6.6, gives the full rules):

  | Test tool | How results are counted |
  | --- | --- |
  | pytest | "passed" and "xpassed" count as passed. "failed" counts as failed. "error" counts as an error. "skipped" and "xfailed" count as skipped. "deselected", warnings and reruns are ignored. "no tests ran" means 0 passed. |
  | jest | Tests passed, failed and skipped are counted as such. "todo" counts as skipped. Each failed test suite counts as an error. |
  | vitest | Tests passed, failed and skipped are counted as such. "todo" counts as skipped. Each failed test file counts as an error. |
  | go test | Each top-level passed, failed or skipped test counts once. Subtests are not counted. When no test is listed as failed, each failed package counts as one error. |
  | cargo test | "passed" and "failed" are counted as such. "ignored" counts as skipped. "measured" and "filtered out" are ignored. |

  So a jest run where every test passed but one test suite failed to load
  makes "all tests pass" false, and a cargo run with ignored tests makes
  "all tests pass" unproven.
- If the output holds summary lines from more than one tool, the counts
  cannot be trusted as one run, so "tests pass" claims are unproven.
- For go test run without its verbose option, the number of passed and
  skipped tests is not known. A failure still makes the claim false. Without
  a failure, a claim with no number is verified and a claim with a number is
  unproven.

### 6.5 Reading the command log

- One command per line. Blank lines and lines starting with `#` are skipped.
- A line may start with a `$ ` prompt, which is ignored.
- A line may start with `[exit=N] ` to record the command's exit code. Without
  it, the exit code is unknown.
- A line with several commands joined by `&&`, `||`, `;` or `|` is split into
  separate commands. Quotes are not understood, so a line is split at these
  marks even when they sit inside quoted text.
- Leading helpers are skipped before matching. The list is complete:
  settings such as `FOO=1`, `sudo`, `env`, `time`, `nohup`, `python -m` and
  `python3 -m`. No other wrapper is skipped.

---

## 7. Capability 3: Checking each claim

### 7.1 What it does

Each claim is compared with the facts from the evidence and gets one verdict.

### 7.2 General rule

If the evidence a claim needs is not provided, the claim is unproven.

### 7.3 Rules per claim kind

| Claim kind | Verified when | False when | Unproven when |
| --- | --- | --- | --- |
| Tests pass | No failures, no errors, at least one test passed, and either the stated number equals the passed number, or no number was stated and no tests were skipped. | Any failure or error, zero tests passed, or the stated number differs from the passed number. | No test output; no known summary line; output from more than one test tool; no number stated and some tests were skipped; or a number stated but the test tool does not give a passed count. |
| File changed | The diff touches the file in any way. | The diff does not touch the file. | No diff, unreadable diff, or an outside path. |
| File added | The diff adds the file. | The file is not in the diff, or is in it but not as added. | No diff, unreadable diff, outside path, or mixed matches (see 7.4). |
| File deleted | The diff deletes the file. | The file is not in the diff, or is in it but not as deleted. | No diff, unreadable diff, outside path, or mixed matches (see 7.4). |
| Command run | A command in the log matches the claimed command. | The log has commands, but none matches. | No command log, or the log holds no commands. |
| No changes to | The diff does not touch the file. | The diff touches the file. | No diff, unreadable diff, outside path, or a bare file name touched only inside folders (see 7.4). |

For "tests pass", missing, unreadable or mixed output is checked first, then
the false cases, then the remaining unproven cases.

### 7.4 Rules for matching files

- Matching is case sensitive.
- A claimed path with a folder (such as `src/api.py`) must match a file in the
  diff exactly.
- A bare file name (such as `utils.py`) matches every file in the diff with
  that name, in any folder.
- When a bare name matches several files, the claim is verified only if all of
  them agree, false if none agree, and unproven if they are mixed.
- For "no changes to" with a bare name: false when the diff touches that name
  at the top of the project, unproven when it touches it only inside folders,
  and verified when no file with that name is in the diff.

### 7.5 Rules for matching commands

- A logged command matches when it is the same as the claimed command, or
  starts with it followed by more words. So "ran pytest" matches
  `pytest -q` and `python -m pytest tests/`, but not `pytest-watch`.
- Matching is case sensitive.
- A command run through a wrapper that is not in the list in section 6.5
  (for example `npx`, `uv run`, `poetry run` or `bash -c "..."`) is not
  found. "I ran pytest" is false when the log only shows `poetry run pytest`.
- Because quotes are not understood, a command named only inside quoted text
  can match by mistake. For example, the log line `echo "done; pytest -q"`
  matches "ran pytest".
- "Command run" checks only that the command ran, not that it succeeded. When
  the exit code is known, the reason mentions it.

### 7.6 Rules for skipped tests

- Skipped tests alone never make "tests pass" false.
- "All tests pass" (no number) is unproven when any test was skipped, and the
  reason gives the number skipped.
- A stated number that equals the passed number stays verified even when some
  tests were skipped.

---

## 8. Capability 4: Producing the receipt

### 8.1 What it does

After every claim is checked, the tool puts the results together into one
receipt. Nothing is saved.

### 8.2 What the receipt contains

| Item | What the user gets |
| --- | --- |
| Receipt identifier | A random label starting with `rcpt_`, for logs only. It cannot be used to look the receipt up later. |
| Created at | The date and time the receipt was made, in UTC, to the second. |
| Overall result | Pass or fail. |
| Verdict counts | How many claims are verified, false and unproven. They add up to the number of claims. |
| Claims | The list of claims in summary order (see 8.3). Can be empty. |
| Ignored sentences | How many sentences gave no claim. |

### 8.3 What each claim in the receipt contains

| Item | What the user gets |
| --- | --- |
| Position | The claim's number, starting at 0. |
| Kind | One of the six claim kinds. |
| Text | The sentence the claim came from (at most 1,000 characters). |
| Subject | The file path, the command, or the stated test number. Empty when "tests pass" has no number. At most 500 characters. |
| Verdict | Verified, false or unproven. |
| Reason | One short sentence that explains the verdict (at most 1,000 characters). The wording may change between versions. |
| Evidence quote | One line from the evidence that the verdict rests on, such as the diff line for the file, the test summary line, or the matching log line. Empty when there is nothing to quote. At most 500 characters. |

Text that is too long is cut and ends in `...`.

### 8.4 Business rules for the overall result

- **Pass** when no claim is false. Unproven claims do not cause a fail.
- **Fail** when at least one claim is false.
- A summary with no claims at all gives **pass**, with all counts at zero.
- A receipt holds at most **200 claims**. A summary that gives more is
  refused as a whole. No partial receipt is ever returned, so a false claim
  can never be hidden by the limit.

### 8.5 Which evidence line is quoted

| Claim kind | Verdict | Quote |
| --- | --- | --- |
| Tests pass | False | The first summary line that shows a failure, error, or zero passed. |
| Tests pass | Verified, or unproven with known summary lines | The last summary line. |
| File changed, added or deleted | Verified, or false because the file is in the diff in another state | The first line of the file's diff entry. |
| No changes to | False, or unproven because of a match inside a folder | The first line of the file's diff entry. |
| Command run | Verified | The first matching log line, as written. |
| Any | Any other case | No quote. |

---

## 9. Capability 5: Command line check

### 9.1 What it does

A person or a CI pipeline runs the check from the command line, pointing it at
files that hold the summary and evidence. The tool prints the receipt and ends
with an exit result that tells the pipeline whether to continue.

### 9.2 Inputs

| Input | Required | Meaning |
| --- | --- | --- |
| Summary file (`--summary`) | Yes | The agent's summary. |
| Diff file (`--diff`) | No | A saved diff. Cannot be used together with `--git`. |
| Use the local code folder (`--git`) | No | Take the uncommitted changes in the current project folder as the diff. Cannot be used together with `--diff`. |
| Test output file (`--tests`) | No | The saved test output. |
| Command log file (`--log`) | No | The saved command log. |
| Machine-readable output (`--json`) | No | Print the receipt in the same form the local service returns. Without it, a short text table is printed. |

### 9.3 Business rules

- The summary file follows the same rules as the summary sent to the local
  service: 1 to 20,000 characters, with at least one character that is not a
  space.
- Each evidence file (`--diff`, `--tests`, `--log`) is at most 2,000,000
  characters.
- Text must not contain the "null" character.
- All files are read as UTF-8 text. A file that cannot be read, or that is
  not valid UTF-8 (for example a diff saved in Latin-1), is bad input and ends
  the check with exit result 2. This differs from `--git`, where text that is
  not valid is replaced (section 9.4).
- The 5 MB request limit and the "allowed items only" rule belong to the
  local service only. They do not apply to the command line check.
- An empty diff file, or `--git` with no changes, means "no files changed".
- The receipt is printed as normal output. Error messages are printed
  separately, as error output.

### 9.4 The `--git` option

- It runs one fixed command to list the uncommitted changes in the current
  project folder. Nothing from the summary or evidence is passed to it. It is
  set up so that the user's own settings cannot change the result or start
  other programs.
- It fails (as bad input) if git is not installed, the folder is not a git
  project, or the project has no commits yet. It also fails if it takes more
  than 30 seconds or its output is too large.
- Text in the changes that is not valid text is replaced, so the check still
  runs.

**What `--git` cannot see:**

- New files that git does not track yet. "File added" claims for them are
  false. The user can make them visible to git first.
- Changes the agent already committed. Claims about them may be false (or
  "no changes to" may be verified). To check committed work, save a diff
  against the starting point and pass it with `--diff`.
- To warn the user, when `--git` is used, the reason of every false "file
  changed", "file added" or "file deleted" claim ends with a note that `--git`
  shows only uncommitted changes to tracked files.

### 9.5 Exit results

| Exit result | Meaning |
| --- | --- |
| 0 | A receipt was made and no claim is false (overall pass). |
| 1 | A receipt was made and at least one claim is false (overall fail). |
| 2 | Bad input or the check could not run: wrong options, a missing or unreadable file, a size limit broken, an invalid character, more than 200 claims, or `--git` failed. No receipt is printed. |

---

## 10. Capability 6: Local service for other tools

### 10.1 What it does

The user starts a small local service on their machine. Other tools (editors,
dashboards, agent hooks in any language) send it a summary and evidence and
get a receipt back. The service keeps nothing between requests.

### 10.2 Starting the service

- By default it listens on this machine only, at address `127.0.0.1`, port
  `8000`. The user can choose another address and port (port 1 to 65535).
- It refuses to start on an address that other machines can reach unless an
  access token is set (section 11).
- It stops when the user presses Ctrl+C.
- It does not encrypt traffic. For use across a network, it must sit behind a
  secure proxy.

### 10.3 What the service offers

| Function | What the caller sends | What the caller gets |
| --- | --- | --- |
| Health check | Nothing. | "ok" and the installed version. Does not need the token. When no token is set, the host check still applies (section 11.2). |
| List of claim kinds | Nothing. | The six claim kinds, in a fixed order, each with a short description and the evidence it is checked against. |
| Check a summary | The summary and any evidence. | A receipt (section 8). |

No other functions exist. There is no built-in documentation page.

### 10.4 Business rules for checking a summary

- **Summary:** required, 1 to 20,000 characters, and must contain at least one
  character that is not a space.
- **Diff, test output, command log:** each optional, at most 2,000,000
  characters.
- **Whole request:** at most 5 MB (5,242,880 bytes).
- **Allowed items:** only the summary and the three evidence items. Anything
  else is refused.
- **Characters:** text must be valid and must not contain the "null"
  character. Tabs and colour codes in test output are allowed.
- **Leaving out vs empty:** leaving an evidence item out and sending it as
  "nothing" mean the same thing: not provided. An empty text means provided
  but empty (section 6.2).
- Text is used exactly as sent. Both common line ending styles are accepted.
- The service only reads the text it is sent. It never runs a command and
  never opens a file named in the summary or evidence.
- A receipt is a successful answer even when its overall result is fail. A
  successful answer means the check ran, not that the agent told the truth.

### 10.5 When the service refuses a request

Every refusal has the same form: a fixed code and a short message. Messages
never repeat the caller's input, unknown item names, or the access token.

| Situation | Refusal code |
| --- | --- |
| The request is not readable as the expected structured text. | `invalid_json` |
| The access token is needed and is missing or wrong. | `unauthorized` |
| The requested function does not exist. | `not_found` |
| The function exists but was called the wrong way. | `method_not_allowed` |
| The request is larger than 5 MB. | `payload_too_large` |
| The request is not marked as structured text. | `unsupported_media_type` |
| No token is set and the request does not come addressed to this machine. | `invalid_host` |
| A rule in section 10.4 is broken, or the summary gives more than 200 claims. | `invalid_request` |
| Something unexpected went wrong inside the service. | `internal_error` |

For `invalid_request`, the message names the first item that failed, for
example "diff: must be at most 2000000 characters". The API spec gives the
exact order in which these checks are made.

---

## 11. Capability 7: Access protection

### 11.1 What it does

It stops other people, other machines and web pages from using the local
service without permission.

### 11.2 Business rules

- **Local only by default.** The service listens on this machine only unless
  the user chooses another address.
- **Access token.** The user can set an access token (the
  `AGENT_RECEIPTS_TOKEN` setting) before starting the service. An empty value
  counts as not set.
  - When a token is set, every call to the claim-kinds list and to the check
    must include it. Without the right token the call is refused
    (`unauthorized`).
  - The health check never needs the token.
  - The token must match exactly, including letter case.
  - The token is never printed, logged or shown in messages.
- **No open network without a token.** The service refuses to start on an
  address other machines can reach unless a token is set.
- **Host check.** When no token is set, the service accepts only requests
  addressed to this machine by name (`localhost`, `127.0.0.1`, `[::1]` or the
  address the service was started on). Others are refused (`invalid_host`).
  This stops a web page from tricking the browser into reaching the local
  service. When a token is set, this check is not needed and is not made.
  - The check applies to all three functions, including the health check. A
    health probe that reaches the service by another name gets
    `invalid_host`, not "ok".
  - A request with no host name is refused.
  - The port part of the name is ignored, and letter case does not matter.
- **No sharing with web pages.** The service does not allow web pages from
  other sites to read its answers.
- **No caching.** Answers from the claim-kinds list and the check are marked
  so they are not stored by browsers or proxies.
- **No command running.** The service never runs commands or opens files. Only
  the command line `--git` option runs one fixed command.

---

## 12. How the functional areas relate

### 12.1 Claims and evidence

- Each claim kind needs exactly one piece of evidence:

  | Claim kind | Needs |
  | --- | --- |
  | Tests pass | Test output |
  | File changed, File added, File deleted, No changes to | Diff |
  | Command run | Command log |

- A claim's subject is what is looked up in the evidence: a file path is
  looked up in the diff, a command in the command log, a test number in the
  test counts.
- Evidence that is not needed by any claim does not change any verdict. It
  is still checked against the input rules (sections 9.3 and 10.4), so text
  that is too long or holds an invalid character is still refused. In the
  command line check, `--git` still runs, and if it fails the check ends with
  exit result 2, even when the summary has no file claims.
- Claims never depend on each other. Each one is checked on its own.

### 12.2 Claim verdicts and the overall result

- Each claim has exactly one verdict.
- The verdict counts are the totals of all claim verdicts.
- The overall result depends only on whether any verdict is false:

  | Verdicts in the receipt | Overall result |
  | --- | --- |
  | No claims | Pass |
  | Only verified and unproven | Pass |
  | At least one false | Fail |

- So **pass does not mean everything was proven.** A receipt full of unproven
  claims still passes. Users should look at the unproven count too.

### 12.3 Overall result and the exit result

- In the command line check, pass gives exit result 0 and fail gives 1. Bad
  input gives 2 and no receipt.
- In the local service, a receipt is always a successful answer, whether it
  passes or fails. A refusal means no receipt was made.

### 12.4 The two ways in and the shared core

- The command line check and the local service use the same rules, so the
  same summary and evidence always give the same claims, verdicts and overall
  result.
- Only the command line check can collect the diff itself (`--git`). The
  local service only reads what it is sent.
- Only the local service has access protection, because only it can be
  reached by other programs.

---

## 13. Inputs and outputs in short

### 13.1 Inputs

| Input | Required | Expected content | Limit |
| --- | --- | --- | --- |
| Summary | Yes | The agent's final message, as plain text, with at least one non-space character. | 20,000 characters |
| Diff | No | The list of file changes, as produced by git. | 2,000,000 characters |
| Test output | No | The raw output of one test run from pytest, jest, vitest, go test or cargo test. | 2,000,000 characters |
| Command log | No | One command per line, optionally with a `$ ` prompt and an `[exit=N] ` exit code. | 2,000,000 characters |
| Access token | Only when set on the service | The exact token the service was started with. | - |

For the local service, the whole request is also capped at 5 MB.

### 13.2 Outputs

| Output | When | What the user receives |
| --- | --- | --- |
| Receipt | The check ran. | Overall pass or fail, verdict counts, the list of claims with verdict, reason and evidence quote, and the number of ignored sentences. |
| Text table | Command line without `--json`. | A short readable version of the receipt. |
| Exit result | Command line. | 0 pass, 1 fail, 2 bad input. |
| Refusal | Local service could not run the check. | A fixed code and a short message. No receipt. |
| Health status | Local service health check. | "ok" and the version. |
| Claim kinds list | Local service. | The six kinds, with descriptions and the evidence each needs. |

---

## 14. Constraints and limitations

**Scope of understanding**

- Only the six claim kinds are recognised. Any other statement ("improved
  performance", "fixed the bug") is ignored unless it names a file or command
  in the recognised way.
- Only fixed English wording is recognised. Rephrased claims may be missed.
- Sentences with words of possibility, condition or negation give few or no
  claims, so some true statements are ignored on purpose.
- Paths with spaces, and files without a known extension or listed name (and
  not in backticks with a `/`), are not recognised.
- Only five test tools are recognised. Output from other tools makes "tests
  pass" claims unproven.

**Scope of checking**

- "Command run" checks that a command ran, not that it succeeded.
- File matching is case sensitive. Outside paths are always unproven.
- The tool trusts the evidence it is given. It cannot tell if the evidence
  itself is fake or incomplete.
- The `--git` option sees only uncommitted changes to files git already
  tracks (section 9.4).
- A saved diff must use the standard `a/` and `b/` path prefixes. With other
  prefixes or no prefix, claims about files in folders become false (section
  6.3).
- Only the listed command helpers are skipped (section 6.5). Commands run
  through other wrappers, such as `poetry run` or `bash -c`, are not matched,
  so the claim is false. Quotes in the command log are not understood.
- go test without its verbose option gives no passed count.

**Size and volume**

- Summary at most 20,000 characters; each evidence item at most 2,000,000
  characters; a service request at most 5 MB.
- At most 200 claims per receipt. More than that refuses the whole check.
- Long texts in the receipt are cut and end in `...`.
- A check with the largest allowed input must finish in under 2 seconds on a
  typical developer laptop. There is no separate time-limit refusal.

**Operation**

- Nothing is stored. A receipt cannot be looked up again by its identifier.
- No AI model, no account key, and no internet connection are used.
- The local service has no encryption of its own and listens on this machine
  only by default.
- The wording of reasons and messages may change between versions. The
  refusal codes, claim kinds and verdict names are fixed.

---

## 15. Open questions

These are carried over from the API spec (section 9.2), plus one raised while
writing this document:

1. Should "command run" be false when the log shows the command failed, even
   though the agent only said it ran it?
2. Should the receipt list the ignored sentences, not just count them, to
   help users see what was skipped?
3. Should `--git` also include new files that git does not track yet?
4. Should the command line check accept the summary from standard input,
   which is handy in agent hooks?
5. Is `8000` the right default port, given that other local tools often use
   it?
6. Should version 1 publish a machine-readable description of the local
   service, or keep it off to reduce what is exposed?
7. Since an all-unproven receipt still passes, should there be an option for
   CI to fail when nothing could be proven (for example, when no evidence was
   given at all)?
