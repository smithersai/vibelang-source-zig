import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import * as oldest from 'v013/source'
import * as previous from 'v015/source'
import * as latest from 'v016/source'

assert.equal(process.version, 'v24.22.2')
const bin = resolve(process.argv[2])
const initial = process.cwd()
const workspace = mkdtempSync(join(tmpdir(), 'vibelang-source-'))
const cases = []
const add = (op, file, text) => cases.push({ op, file, text })

function buildCases() {
  const files = ['.ts', 'd.ts', 'x.ts', 'x.tsx', 'x.cts', 'x.mts', 'x.cjs', 'x.TS',
    'x.ts.map', 'x.d.ts', 'x.d.tsx', 'x.d.a.ts', 'x.d.mts', 'x.d.cts', 'x.d.foo.mts',
    'x.d.vibe.ts', 'x.d.vibex.ts', 'x.d..ts', 'x.d.z.a.ts', 'x.d.a\\b.ts', 'x.d.a/b.ts',
    'x.vibe', 'x.vibex', 'thing.ts\n', '😀.ts', '\ue000.ts', 'x\0.ts', 'x\0.vibe']
  for (const prefix of ['', '\ufeff', '#!\n', '#!bin\r\n', '\ufeff#!bin\n', '#!bin\r', '\n', ' ']) {
    for (const suffix of ['', '\nnext', '\r\nnext', '\t  ', ' X', 's', '\rnext', '\u2028']) {
      for (const file of files) add('hasVibeDirective', file, prefix + '// @vibe' + suffix)
    }
  }
  mkdirSync('src')
  mkdirSync('src/blocked.ts')
  mkdirSync('src/disk/sub', { recursive: true })
  symlinkSync('disk/sub', 'src/link')
  symlinkSync('absent', 'src/dangling.ts')
  symlinkSync('x.ts', 'src/alias.ts')
  for (const name of [...files, 'blocked.vibe', 'dangling.vibe', 'old.vibex', 'old.vibe',
    'x.d.css.ts', 'x.d.vibe', 'x.d.vibe.vibe', 'x.d.css.vibe', 'decomposed-e\u0301.ts', 'other']) {
    if (!name.includes('\0') && !name.includes('/')) writeFileSync(join('src', name), '// @vibe')
  }
  writeFileSync('src/disk/x.ts', 'ordinary')
  for (const length of [0, 1, 4087, 4088, 4089, 4096, 8192, 8193, 65536]) {
    const spaces = ' '.repeat(length)
    const lines = ['// @vibe' + spaces, '// @vibe' + spaces + 'x', '#!' + spaces + '\n// @vibe',
      '\ufeff#!' + spaces + '\r\n// @vibe\t\nrest', '#!' + spaces + '\r// @vibe']
    lines.forEach((text, i) => {
      const name = 'src/prefix-' + length + '-' + i + '.ts'
      writeFileSync(name, text)
      add('hasVibeDirective', name, text)
      add('fileHasVibeDirective', name)
      add('isVibeLangFile', name)
    })
  }
  for (const name of [...files, 'absent.vibe', 'absent.vibex', 'missing.ts', 'blocked.ts',
    'alias.ts', 'dangling.ts', 'old.ts', 'old.tsx', 'link/../x.ts', 'x.ts/child.ts',
    './x.ts/', 'other', '../src/old.ts', 'disk/../../src/old.tsx', 'x.d.vibe.ts']) {
    const file = 'src/' + name
    for (const key of ['resolveSource', 'fileHasVibeDirective', 'isVibeLangFile']) add(key, file)
    if (!file.includes('\0')) add('resolveSource', resolve(file))
  }
  mkdirSync('bad')
  symlinkSync('loop.ts', 'bad/loop.ts')
  for (const key of ['resolveSource', 'fileHasVibeDirective', 'isVibeLangFile']) add(key, 'bad/loop.ts')
  for (const file of ['src', './src/', 'src/link/..', 'src/missing', 'src/x.ts', 'bad', 'src\0']) {
    add('listSources', file)
  }
}

function reference(api, { op, file, text }) {
  try {
    return api[op](file, text) ?? null
  } catch (error) {
    if (!error.code) throw error
    return { failure: error.code }
  }
}

try {
  process.chdir(workspace)
  buildCases()
  const child = spawnSync(bin, { input: JSON.stringify(cases), encoding: 'utf8', maxBuffer: 16 << 20 })
  assert.equal(child.status, 0, child.stderr)
  const actual = JSON.parse(child.stdout)
  assert.equal(actual.length, cases.length)
  for (const [pin, api] of [['0.0.13', oldest], ['0.0.15', previous], ['0.0.16', latest]]) {
    const failures = []
    for (const [i, input] of cases.entries()) {
      const expected = reference(api, input)
      if (JSON.stringify(expected) !== JSON.stringify(actual[i])) {
        failures.push({ i, op: input.op, file: input.file, expected, actual: actual[i] })
      }
    }
    if (failures.length) console.error(failures.slice(0, 5))
    assert.equal(failures.length, 0, 'source lookup mismatches on ' + pin)
    console.log(pin, cases.length, 'comparisons across all five exports passed')
  }
} finally {
  process.chdir(initial)
  rmSync(workspace, { recursive: true, force: true })
}
