import { afterEach, describe, expect, test, vi } from 'vitest'
import {
  QUICK_PICKS,
  addDays,
  buildDue,
  formatDue,
  isDue,
  toDateKey,
} from './dueDate'

// Monday, December 28th 2026.
const TODAY = '2026-12-28'

afterEach(() => {
  vi.useRealTimers()
})

describe('toDateKey', () => {
  test('gives the local day, with zero padding', () => {
    expect(toDateKey(new Date(2027, 0, 4, 23, 59))).toBe('2027-01-04')
    expect(toDateKey(new Date(2026, 11, 28, 0, 0))).toBe('2026-12-28')
  })
})

describe('isDue', () => {
  test.each(['2026-12-28', '2026-12-28T15:00', '2028-02-29', '2026-01-01T00:00'])(
    'accepts %s',
    (value) => {
      expect(isDue(value)).toBe(true)
    }
  )

  test.each([
    ['an empty string', ''],
    ['free text', 'Monday 9:00am'],
    ['February 30th', '2026-02-30'],
    ['February 29th outside a leap year', '2027-02-29'],
    ['month 13', '2026-13-01'],
    ['day 0', '2026-12-00'],
    ['hour 25', '2026-12-28T25:00'],
    ['minute 60', '2026-12-28T10:60'],
    ['seconds', '2026-12-28T10:00:00'],
    ['a time zone', '2026-12-28T10:00Z'],
    ['a number', 20261228],
    ['null', null],
    ['undefined', undefined],
  ])('rejects %s', (_name, value) => {
    expect(isDue(value)).toBe(false)
  })
})

describe('addDays', () => {
  test('crosses month and year ends', () => {
    expect(addDays(TODAY, 0)).toBe('2026-12-28')
    expect(addDays(TODAY, 1)).toBe('2026-12-29')
    expect(addDays(TODAY, 7)).toBe('2027-01-04')
    expect(addDays('2027-03-01', -1)).toBe('2027-02-28')
    expect(addDays('2028-02-28', 1)).toBe('2028-02-29')
  })

  test('gives no date for a bad start', () => {
    expect(addDays('soon', 1)).toBe('')
  })
})

describe('quick picks', () => {
  test('are today, tomorrow and a week from today', () => {
    const picks = Object.fromEntries(
      QUICK_PICKS.map((pick) => [pick.label, addDays(TODAY, pick.days)])
    )

    expect(picks).toEqual({
      Today: '2026-12-28',
      Tomorrow: '2026-12-29',
      'Next week': '2027-01-04',
    })
  })
})

describe('buildDue', () => {
  test('a date alone is a day with no time', () => {
    expect(buildDue('2026-12-28')).toBe('2026-12-28')
    expect(buildDue('2026-12-28', '')).toBe('2026-12-28')
  })

  test('a date and a time are joined, without seconds', () => {
    expect(buildDue('2026-12-28', '15:00')).toBe('2026-12-28T15:00')
    expect(buildDue('2026-12-28', '15:00:30')).toBe('2026-12-28T15:00')
  })

  test('no date is no due date, even with a time', () => {
    expect(buildDue('', '')).toBe('')
    expect(buildDue('', '15:00')).toBe('')
  })

  test('a date the browser should never give is no due date', () => {
    expect(buildDue('12/28/2026', '15:00')).toBe('')
  })
})

describe('formatDue', () => {
  test.each([
    ['2026-12-28', 'Today'],
    ['2026-12-28T15:00', 'Today 3:00 PM'],
    ['2026-12-28T00:05', 'Today 12:05 AM'],
    ['2026-12-28T12:00', 'Today 12:00 PM'],
    ['2026-12-28T08:00', 'Today 8:00 AM'],
    ['2026-12-29', 'Tomorrow'],
    ['2026-12-29T09:30', 'Tomorrow 9:30 AM'],
    ['2026-12-27', 'Yesterday'],
    ['2027-01-04', 'Mon, Jan 4'],
    ['2027-01-04T23:59', 'Mon, Jan 4 11:59 PM'],
    ['2026-12-30', 'Wed, Dec 30'],
    ['2026-12-20', 'Sun, Dec 20'],
    ['2027-06-29', 'Tue, Jun 29'],
    ['2028-02-29', 'Tue, Feb 29, 2028'],
    ['2025-07-04', 'Fri, Jul 4, 2025'],
  ])('%s reads as %s', (due, expected) => {
    expect(formatDue(due, TODAY)).toBe(expected)
  })

  test('uses the current day when none is given', () => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(2026, 11, 28, 23, 30))

    expect(formatDue('2026-12-28T15:00')).toBe('Today 3:00 PM')

    vi.setSystemTime(new Date(2026, 11, 29, 0, 30))

    expect(formatDue('2026-12-28T15:00')).toBe('Yesterday 3:00 PM')
  })

  test.each([['', ''], ['Monday 9:00am', ''], [undefined, ''], ['2026-02-30', '']])(
    '%j gives an empty string',
    (due, expected) => {
      expect(formatDue(due, TODAY)).toBe(expected)
    }
  )
})
