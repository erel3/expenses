# Deliberate changes to the recorded cases

`cases.json` holds what parse.js answered to every call its test suite made (`record.mjs`,
2026-12-08). The Swift parser replaced parse.js; where it now answers differently on purpose, the
case was changed by hand and is listed here. Do not record again from parse.js: it would undo these.

- 2026-12-08, cases 23, 25, 27, 33, 36, 39 (`reparseLines`, Freedom foreign rows): a statement's
  foreign tenge is shared in whole tiyn by the largest remainder, so no row takes more than a tiyn
  of the rounding; parse.js gave all of it to the last row. Two rows per case move by 0.01 ₸, the
  sum stays the bank's figure.
- 2026-12-09, cases 21, 22, 24, 26, 28, 32, 34, 35, 37, 38, 315, 316, 322, 358, 359, 360, 362, 364,
  365, 367, 370, 371 (`parseStatement`): the rows of the day a statement was issued on are kept (the
  owner imported a statement and its last day was missing); they show until a statement listing
  that whole day comes (`ownRows`). Every earlier row is unchanged; only issue-day rows were added.
