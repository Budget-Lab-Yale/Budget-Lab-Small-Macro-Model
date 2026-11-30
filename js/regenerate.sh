#!/usr/bin/env bash
# Regenerate everything the JS port derives from data/, parameters.R and the
# preset files, then check it against R. Run from the repository root:
#
#   bash js/regenerate.sh <reference-values.csv>
#
# Steps: write js/model-data.json, write the R reference runs, run the JS
# tests, and write the interactive's reference table to the given path.
# Stops at the first failing step.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "Usage: bash js/regenerate.sh <reference-values.csv>" >&2
  exit 2
fi
if [ ! -f js/export-data.R ]; then
  echo "Run from the repository root." >&2
  exit 2
fi

Rscript --vanilla js/export-data.R
Rscript --vanilla js/make-fixtures.R
node --test js/test/*.test.mjs
node js/reference-values.mjs "$1"
