import type { Register } from 'claude-code'

type Row = {
  id: string
  label: string
  name?: string
  status: string
  tokenCount: number
  contextWindowSize?: number
  cwd: string
}

// The label is model-written text and a row body draws escape sequences and
// line breaks, so whole sequences, bidirectional controls (which can reorder
// the row) and control characters are removed before it reaches the terminal.
const ESCAPES = /\u001b(?:\[[0-?]*[ -/]*[@-~]|\][^\u0007\u001b]*(?:\u0007|\u001b\\)?)/g
const BIDI = /[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/g

const flat = (text: string): string =>
  text
    .replace(ESCAPES, '')
    .replace(BIDI, '')
    .replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ')
    .trim()

export const rowText = (row: Row): string => {
  const label = flat(row.label || row.name || row.id)
  const parts = [label, row.status]

  if (row.contextWindowSize !== undefined && row.contextWindowSize > 0) {
    parts.push(`${Math.round((row.tokenCount / row.contextWindowSize) * 100)}%`)
  }

  const leaf = flat(row.cwd.split(/[\\/]/).filter(Boolean).pop() ?? row.cwd)
  if (leaf && leaf !== label) parts.push(leaf)

  return parts.join(' · ')
}

export const register: Register = on => {
  on('ui.render', { component: 'AgentRow' }, ($, e, next) => {
    // A body that arrives set is the person's own row setting: leave it.
    if (e.props.body !== undefined) return next(e)

    return next({ ...e, props: { ...e.props, body: rowText(e.props) } })
  })
}
