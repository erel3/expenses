# Deliberate changes to the recorded cases

`cases.json` holds what parse.js answered to every call its test suite made (`record.mjs`,
2026-12-08). The Swift parser replaced parse.js; where it now answers differently on purpose, the
case was changed by hand and is listed here. Do not record again from parse.js: it would undo these.

- 2026-12-08, cases 23, 25, 27, 33, 36, 39 (`reparseLines`, Freedom foreign rows): a statement's
  foreign tenge is shared in whole tiyn by the largest remainder, so no row takes more than a tiyn
  of the rounding; parse.js gave all of it to the last row. Two rows per case move by 0.01 ₸, the
  sum stays the bank's figure.
- 2026-12-08, case 101 (`reparseLines`, categories): between a payment's own category and its
  merchant's, the later correction wins (owner: a tap on a category always changes it). The
  payment given "gifts" on 21 Nov follows the WOLT.COM rule set on 22 Nov: "delivery". parse.js
  let a payment's own category beat its merchant's whenever it was set. The owner's data: no
  payment moves (BaselineTests).
