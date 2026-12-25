#!/bin/zsh
# Fails if tracked files contain something that looks like personal data or a secret.
# Phone numbers must come from ranges reserved for fiction, or be the Saudi samples 055 000 00xx and 011 000 00xx.
# Email addresses must use example.com and the like, or the misspelled gmial.com that the tests need.
# Extra private words can be listed,
# one per line, in the file named by PRIVATE_WORDS (keep that file outside the repository).
set -uo pipefail
cd "${0:A:h}/.."
bad=0
[[ -n "$(git ls-files --cached --others --exclude-standard | head -1)" ]] || { echo "Run this inside the git repository."; exit 1; }
files=("${(@f)$(git ls-files --cached --others --exclude-standard | grep -vE '\.(png|icns|jpg|vectorcraft|pbxproj|xcscheme)$')}")
report() { [[ -n "$2" ]] && { echo "✘ $1"; echo "$2"; bad=1; }; return 0 }

report "Email address" "$(grep -noEI '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' $files | grep -viE '@([a-z]+\.)?example\.(com|edu|org|sa)$|@gmial\.com$|:(a|mona)@gmail\.com$')"
report "Home folder path" "$(grep -nEI '/Users/[A-Za-z]' $files | grep -v '^scripts/check-privacy.sh')"
report "Key or token" "$(grep -nEI 'BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[A-Z0-9]{16}' $files | grep -v '^scripts/check-privacy.sh')"
report "Phone number outside the fictional ranges" "$(grep -noEI '(\+|00)[0-9][0-9 ()-]{8,}[0-9]|0[0-9]{2,3}[ -]?[0-9]{3}[ -]?[0-9]{4}' $files | grep -vE '555[ -]?01([0-9]{2})?$|20 ?7946( ?0([0-9]{3})?)?$|0{5}[0-9]{1,3}$|50 ?000 ?00[0-9]{2}$|55 ?000 ?00[0-9]{2}$|0559999999$|00000000-0000')"
if [[ -n "${PRIVATE_WORDS:-}" ]]; then report "Private word" "$(grep -nFIi -f "$PRIVATE_WORDS" $files | cut -d: -f1,2)"; fi
(( bad )) && exit 1
echo "✓ No personal data or secrets found in ${#files} files."
