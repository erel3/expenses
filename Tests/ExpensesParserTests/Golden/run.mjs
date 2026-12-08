// One whole read through parse.js, for DataOracleTests: input {text, edits, rules, rates, now}
// (a JSON file) -> what reparseLines, captured, subscriptions, categories, the rules list and the
// banks give, as one JSON object on stdout.
//   node run.mjs input.json [path/to/parse.js]
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const lib = createRequire(import.meta.url)(resolve(process.argv[3] || join(here, '../../../../expenses-capture/parse.js')))
const input = JSON.parse(readFileSync(process.argv[2], 'utf8'))
const now = new Date(input.now)
const report = []
const deleted = []
const entries = lib.reparseLines(input.text, input.edits, report, input.rules, deleted, input.rates)
process.stdout.write(JSON.stringify({
  entries,
  report,
  deleted,
  captured: lib.captured(input.text, input.rules, input.edits),
  subscriptions: lib.subscriptions(entries, input.edits, now),
  categories: lib.categories(input.edits),
  ruleList: lib.ruleList(input.rules),
  banks: lib.banks(input.rules),
}))
