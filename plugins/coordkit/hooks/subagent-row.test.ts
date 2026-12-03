import { expect, test } from 'claude-code/testing'

const PROPS = {
  id: 'a1',
  description: 'map the repo',
  type: 'Explore',
  status: 'running',
  kind: 'local_agent',
  taskStatus: 'running',
  label: 'Reading\n\u001b[31m\u202ehooks\u001b]8;;http://x\u0007',
  startTime: 0,
  cwd: '/work/coordkit',
  contextWindowSize: 200000,
  tokenCount: 50000,
  tokenSamples: [50000],
  hasRow: true,
  rowIds: ['a1'],
  isHidden: false,
} as const

const drawn = async ($: any, on: any, props: object): Promise<string | undefined> => {
  let body: string | undefined
  on('ui.render', { component: 'AgentRow' }, ($: any, e: any, next: any) => {
    body = e.props.body
    return next(e)
  })
  const ui = await $.ui.mount({
    plugin: 'coordkit',
    surface: 'terminal',
    component: 'AgentRow',
    requestId: 'a1',
    props,
  })
  await ui.unmount()
  return body
}

test('a subagent row shows label, status, context share and directory', async ($, on) => {
  expect(await drawn($, on, PROPS)).toBe('Reading hooks · running · 25% · coordkit')
})

test('a row the person already draws is left alone', async ($, on) => {
  expect(await drawn($, on, { ...PROPS, body: 'mine' })).toBe('mine')
})
