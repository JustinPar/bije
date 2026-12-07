// Bubble grouping for the conversation screen (port of BijeKit's MessageLayout.swift).
// Consecutive messages of one author less than 2 minutes apart on the same day form a run: the
// author name on the first bubble of the run, the avatar next to the last one. A day separator
// precedes the first message of each day. Unlike Swift (newest first), the web passes and gets
// items oldest first; the rules are the same.

import { dayLabel, sameDay } from './dates'

export const GROUPING_WINDOW_S = 120

export interface LayoutItem {
  authorId: string
  date: Date
  isSystem: boolean
}

export interface Position {
  startsRun: boolean
  endsRun: boolean
  /** Label drawn above this message, null when it is on the same day as the previous one. */
  daySeparator: string | null
}

function sameRun(earlier: LayoutItem, later: LayoutItem, timeZone?: string): boolean {
  const gap = (later.date.getTime() - earlier.date.getTime()) / 1000
  return (
    !earlier.isSystem &&
    !later.isSystem &&
    earlier.authorId === later.authorId &&
    gap >= 0 &&
    gap < GROUPING_WINDOW_S &&
    sameDay(earlier.date, later.date, timeZone)
  )
}

/** `itemsOldestFirst` in chronological order; the result is in the same order. */
export function positions(itemsOldestFirst: LayoutItem[], now: Date, timeZone?: string): Position[] {
  return itemsOldestFirst.map((item, index) => {
    const previous = index > 0 ? itemsOldestFirst[index - 1] : null
    const next = index + 1 < itemsOldestFirst.length ? itemsOldestFirst[index + 1] : null
    const newDay = previous ? !sameDay(previous.date, item.date, timeZone) : true
    return {
      startsRun: previous ? !sameRun(previous, item, timeZone) : true,
      endsRun: next ? !sameRun(item, next, timeZone) : true,
      daySeparator: newDay ? dayLabel(item.date, now, timeZone) : null,
    }
  })
}
