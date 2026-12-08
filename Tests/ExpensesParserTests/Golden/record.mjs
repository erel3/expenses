// Records every call expenses-capture's test suite makes into parse.js, with what parse.js gave
// back: the golden cases ParserGoldenTests replays against the Swift parser. Run while parse.js is
// still the reference (architecture v2, P1-P2); afterwards cases.json is the record, changed by
// hand where the Swift parser answers differently on purpose (CHANGES.md): never record again.
//   node record.mjs [path/to/expenses-capture]   (default: ../../../../expenses-capture)
import { cpSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve, dirname } from 'node:path'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const capture = resolve(process.argv[2] || join(here, '../../../../expenses-capture'))
const work = mkdtempSync(join(tmpdir(), 'golden-'))
const out = mkdtempSync(join(tmpdir(), 'golden-out-'))
for (const f of readdirSync(capture)) if (f.endsWith('.js') || f.endsWith('.mjs')) cpSync(join(capture, f), join(work, f))
renameSync(join(work, 'parse.js'), join(work, 'parse.real.js'))
writeFileSync(join(work, 'parse.js'), `
const real = require('./parse.real.js')
const fs = require('fs')
const cases = []
const copy = (v) => (v === undefined ? null : JSON.parse(JSON.stringify(v, (k, x) => (x instanceof Date ? { date: x.getTime() } : x))))
const at = Date.now()
const wrapped = { ...real }
for (const name of ${JSON.stringify(['parse', 'reparseLines', 'captured', 'parseStatement', 'categories', 'subscriptions', 'shouldSave', 'ruleFor', 'ruleList', 'activeRules', 'banks', 'amountsIn', 'suggestRule', 'previewRule', 'anonymizeStatement', 'purge', 'baseCurrency'])}) {
  wrapped[name] = (...args) => {
    const given = copy(args)
    const now = Date.now()
    try {
      const result = real[name](...args)
      const c = { fn: name, args: given, now, result: copy(result) }
      if (name === 'reparseLines') c.report = copy(args[2]) || [], c.deleted = copy(args[4]) || []
      cases.push(c)
      return result
    } catch (e) {
      cases.push({ fn: name, args: given, now, error: String(e && e.message) })
      throw e
    }
  }
}
process.on('exit', () => fs.writeFileSync(${JSON.stringify(out)} + '/' + process.pid + '.json', JSON.stringify(cases)))
module.exports = wrapped
`)
try {
  execFileSync('node', ['--test'], { cwd: work, stdio: ['ignore', 'ignore', 'inherit'] })
} catch (e) {
  console.error('the capture tests failed: fix them before recording')
  process.exit(1)
}
const cases = readdirSync(out).sort().flatMap((f) => JSON.parse(readFileSync(join(out, f), 'utf8')))
writeFileSync(join(here, 'cases.json'), cases.map((c) => JSON.stringify(c)).join('\n') + '\n')
rmSync(work, { recursive: true })
rmSync(out, { recursive: true })
console.log(`${cases.length} cases`)
