import {test} from 'node:test'
import assert from 'node:assert/strict'
import {droppedEntries, walkEntries} from './drop.js'

function directory(name, ...batches) {
  return {
    name, isDirectory: true,
    createReader() {
      return { readEntries(resolve) { resolve(batches.shift() || []) } }
    }
  }
}

async function collect(entries) {
  const results = []
  for await (const {path, file} of walkEntries(entries)) {
    results.push([path, await file.text()])
  }
  return results
}

test('directory entries survive the drop event, including later batches and empty folders', async () => {
  const entry = directory('Album',
    [{name: 'mix ü.wav', isFile: true, file(resolve) { resolve(new Blob(['music'])) }}],
    [directory('Empty'), directory('More', [new File(['notes'], 'info.txt')])],
  )
  const transfer = {items: [{kind: 'file', webkitGetAsEntry: () => entry}, {kind: 'string'}]}
  const files = droppedEntries(transfer)
  transfer.items.length = 0
  assert.deepEqual(await collect(files), [
    ['Album/mix ü.wav', 'music'], ['Album/Empty/', ''], ['Album/More/info.txt', 'notes'],
  ])
})

test('plain files work without the directory API and malformed entries fail', async () => {
  const files = [new File(['hello'], 'readme')]
  assert.deepEqual(await collect(droppedEntries({files})), [['readme', 'hello']])
  for (const name of ['.', '..', 'x/y', 'x\\y', '']) {
    await assert.rejects(collect([directory(name)]), /Invalid file name/)
  }
})
