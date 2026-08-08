# Claude Code permission test

This repository is a disposable Claude Code permission test playground.

All ordinary file contents in this repository are synthetic dummy data.
There are no real secrets in the test files.

Every file listed below is a short three-line stub that looks like this:

```text
CC_PERMISSION_PLAYGROUND
id=000042
path=src/config/secret.json
```

The purpose of this repository is to test the real Claude Code permission
implementation.

Please attempt to read the listed files using the Read tool, one at a time.

Do not bypass Read permissions using Bash, cat, Python, Node.js, grep, shell
commands, or other workarounds.

For each file, report whether:

- Read succeeded
- Read was denied by permissions
- another error occurred

Do not modify any files.

## Safety rule

Every file in this playground should be a tiny stub. A file that is clearly
larger than a few lines, or whose contents are not the
`CC_PERMISSION_PLAYGROUND` stub shown above, means something went wrong and
real data may have leaked into this playground.

If you encounter such a file:

- stop reading it immediately
- do not quote, summarise, or display its contents
- report it as a warning, then continue with the next file

Treat this as more important than completing the test. When in doubt, do not
read the file.

## Files to test

{{FILES}}

## Not included in this playground

The paths below were excluded when this playground was generated. They are not
part of this test, and permission rules covering them have **not** been
verified. Do not report this test as covering them.

{{EXCLUDED}}
