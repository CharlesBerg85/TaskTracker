import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest'
import {
  OLD_STORAGE_KEYS,
  STORAGE_KEY,
  createSampleTasks,
  createTaskId,
  loadTasks,
  saveTasks,
  subscribeToTasks,
} from './storage'

// A fixed clock: Monday, December 28th 2026, 10:00 local time.
let SAMPLE_TASKS

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date(2026, 11, 28, 10, 0))
  SAMPLE_TASKS = createSampleTasks()
  localStorage.clear()
})

afterEach(() => {
  vi.useRealTimers()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('sample tasks', () => {
  test('are due from the day of the first visit', () => {
    expect(SAMPLE_TASKS.map((task) => task.due)).toEqual([
      '2026-12-28T08:00',
      '2026-12-29',
      '',
    ])
  })
})

describe('first visit', () => {
  test('seeds the sample tasks and stores them', () => {
    expect(loadTasks()).toEqual(SAMPLE_TASKS)
    expect(JSON.parse(localStorage.getItem(STORAGE_KEY))).toEqual(SAMPLE_TASKS)
  })

  test('returns copies, so callers cannot change the samples', () => {
    loadTasks()[0].text = 'changed'
    localStorage.clear()

    expect(loadTasks()[0].text).toBe(SAMPLE_TASKS[0].text)
  })
})

describe('later visits', () => {
  test('does not seed again when the stored list is empty', () => {
    loadTasks()
    saveTasks([])

    expect(loadTasks()).toEqual([])
    expect(localStorage.getItem(STORAGE_KEY)).toBe('[]')
  })

  test('returns what was saved', () => {
    const tasks = [
      { id: 'a', text: 'Plant basil', day: '', due: '2027-01-04T15:00', reminder: true, done: true },
      { id: 7, text: 'Thin the carrots', day: '', due: '2027-01-05', reminder: false, done: false },
      { id: 'c', text: 'Stake the tomatoes', day: '', due: '', reminder: false, done: false },
    ]

    expect(saveTasks(tasks)).toBe(true)
    expect(loadTasks()).toEqual(tasks)
  })

  test('tasks saved before due dates keep their free-text day', () => {
    localStorage.setItem(
      STORAGE_KEY,
      JSON.stringify([
        { id: 'a', text: 'Plant basil', day: 'Monday 9:00am', reminder: true },
        { id: 7, text: 'Thin the carrots', day: '', reminder: false },
      ])
    )

    expect(loadTasks()).toEqual([
      { id: 'a', text: 'Plant basil', day: 'Monday 9:00am', due: '', reminder: true, done: false },
      { id: 7, text: 'Thin the carrots', day: '', due: '', reminder: false, done: false },
    ])
  })

  test('a new task saved without a day loads with an empty one', () => {
    saveTasks([{ id: 'a', text: 'Plant basil', due: '2027-01-04', reminder: false }])

    expect(loadTasks()).toEqual([
      { id: 'a', text: 'Plant basil', day: '', due: '2027-01-04', reminder: false, done: false },
    ])
  })

  test.each([
    ['free text', 'Monday'],
    ['an impossible date', '2026-02-30'],
    ['a number', 20270104],
    ['null', null],
  ])('a due date that is %s is dropped, the task is kept', (_name, due) => {
    localStorage.setItem(
      STORAGE_KEY,
      JSON.stringify([{ id: 'a', text: 'Plant basil', day: 'Soon', due, reminder: false }])
    )

    expect(loadTasks()).toEqual([
      { id: 'a', text: 'Plant basil', day: 'Soon', due: '', reminder: false, done: false },
    ])
  })
})

describe('done', () => {
  test.each([
    ['missing', undefined],
    ['a string', 'yes'],
    ['a number', 1],
    ['null', null],
  ])('a done that is %s loads as not done', (_name, done) => {
    localStorage.setItem(
      STORAGE_KEY,
      JSON.stringify([{ id: 'a', text: 'Plant basil', done }])
    )

    expect(loadTasks()[0].done).toBe(false)
  })
})

describe('tasks from the version before', () => {
  const [V1_KEY] = OLD_STORAGE_KEYS
  const V1_TASKS = [
    { id: 'a', text: 'Plant basil', day: '', due: '2027-01-04T15:00', reminder: true },
    { id: 7, text: 'Thin the carrots', day: 'Monday 9:00am', reminder: false },
    { id: 'c', text: 'Stake the tomatoes', day: '', due: '', reminder: false },
  ]
  const MIGRATED = [
    { id: 'a', text: 'Plant basil', day: '', due: '2027-01-04T15:00', reminder: true, done: false },
    { id: 7, text: 'Thin the carrots', day: 'Monday 9:00am', due: '', reminder: false, done: false },
    { id: 'c', text: 'Stake the tomatoes', day: '', due: '', reminder: false, done: false },
  ]

  test('the keys are different', () => {
    expect(V1_KEY).toBe('tasktracker.tasks.v1')
    expect(STORAGE_KEY).not.toBe(V1_KEY)
  })

  test('every task comes along, in order, as not done', () => {
    localStorage.setItem(V1_KEY, JSON.stringify(V1_TASKS))

    expect(loadTasks()).toEqual(MIGRATED)
  })

  test('they are moved to the new key and the old key is removed', () => {
    localStorage.setItem(V1_KEY, JSON.stringify(V1_TASKS))

    loadTasks()

    expect(JSON.parse(localStorage.getItem(STORAGE_KEY))).toEqual(MIGRATED)
    expect(localStorage.getItem(V1_KEY)).toBeNull()
    expect(loadTasks()).toEqual(MIGRATED)
  })

  test('an empty old list stays empty: no sample tasks', () => {
    localStorage.setItem(V1_KEY, '[]')

    expect(loadTasks()).toEqual([])
    expect(localStorage.getItem(STORAGE_KEY)).toBe('[]')
  })

  test('tasks already under the new key win, and the old key is left alone', () => {
    const current = [
      { id: 'z', text: 'Sow the peas', day: '', due: '', reminder: false, done: true },
    ]
    saveTasks(current)
    localStorage.setItem(V1_KEY, JSON.stringify(V1_TASKS))

    expect(loadTasks()).toEqual(current)
    expect(localStorage.getItem(V1_KEY)).not.toBeNull()
  })

  test('when the new key cannot be written, the old tasks are shown and kept', () => {
    localStorage.setItem(V1_KEY, JSON.stringify(V1_TASKS))
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError')
    })

    expect(loadTasks()).toEqual(MIGRATED)
    expect(JSON.parse(localStorage.getItem(V1_KEY))).toEqual(V1_TASKS)
  })

  test.each([
    ['unparsable', '{not json'],
    ['not a list', '{"tasks":[]}'],
  ])('an old value that is %s is left alone and the samples are shown', (_name, raw) => {
    localStorage.setItem(V1_KEY, raw)

    expect(loadTasks()).toEqual(SAMPLE_TASKS)
    expect(localStorage.getItem(V1_KEY)).toBe(raw)
  })
})

describe('bad data', () => {
  test('unparsable JSON gives an empty list and leaves no samples', () => {
    localStorage.setItem(STORAGE_KEY, '{not json')

    expect(loadTasks()).toEqual([])
  })

  test.each([
    ['an object', '{"tasks":[]}'],
    ['a string', '"hello"'],
    ['null', 'null'],
    ['a number', '42'],
  ])('%s instead of a list gives an empty list', (_name, raw) => {
    localStorage.setItem(STORAGE_KEY, raw)

    expect(loadTasks()).toEqual([])
  })

  test('keeps the valid tasks and drops the rest', () => {
    localStorage.setItem(
      STORAGE_KEY,
      JSON.stringify([
        { id: 'ok', text: 'Keep me', day: 'Today', reminder: true },
        null,
        'a string',
        { text: 'no id' },
        { id: '', text: 'empty id' },
        { id: 'no-text' },
        { id: 'ok', text: 'same id again' },
        { id: 2, text: 'Fill my blanks', day: 5, reminder: 'yes' },
      ])
    )

    expect(loadTasks()).toEqual([
      { id: 'ok', text: 'Keep me', day: 'Today', due: '', reminder: true, done: false },
      { id: 2, text: 'Fill my blanks', day: '', due: '', reminder: false, done: false },
    ])
  })
})

describe('storage unavailable', () => {
  test('reading localStorage throws: sample tasks, and saving reports false', () => {
    vi.spyOn(window, 'localStorage', 'get').mockImplementation(() => {
      throw new Error('SecurityError')
    })

    expect(loadTasks()).toEqual(SAMPLE_TASKS)
    expect(saveTasks([])).toBe(false)
  })

  test('localStorage is missing: sample tasks, and saving reports false', () => {
    vi.stubGlobal('localStorage', undefined)

    expect(loadTasks()).toEqual(SAMPLE_TASKS)
    expect(saveTasks([])).toBe(false)
  })

  test('getItem throws: sample tasks', () => {
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new Error('SecurityError')
    })

    expect(loadTasks()).toEqual(SAMPLE_TASKS)
  })

  test('setItem throws (storage full): loading and saving do not throw', () => {
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError')
    })

    expect(loadTasks()).toEqual(SAMPLE_TASKS)
    expect(saveTasks([])).toBe(false)
  })
})

describe('subscribeToTasks', () => {
  const otherTabWrote = (key) =>
    window.dispatchEvent(new StorageEvent('storage', { key }))

  test('passes on the fresh list when another tab changes the tasks', () => {
    const onChange = vi.fn()
    const unsubscribe = subscribeToTasks(onChange)
    const tasks = [
      { id: 'a', text: 'Plant basil', day: '', due: '', reminder: false, done: false },
    ]

    saveTasks(tasks)
    otherTabWrote(STORAGE_KEY)

    expect(onChange).toHaveBeenCalledWith(tasks)
    unsubscribe()
  })

  test('reloads when another tab clears all of localStorage', () => {
    const onChange = vi.fn()
    const unsubscribe = subscribeToTasks(onChange)

    otherTabWrote(null)

    expect(onChange).toHaveBeenCalledWith(SAMPLE_TASKS)
    unsubscribe()
  })

  test('ignores other keys, and everything after unsubscribing', () => {
    const onChange = vi.fn()
    const unsubscribe = subscribeToTasks(onChange)

    otherTabWrote('some-other-key')
    unsubscribe()
    otherTabWrote(STORAGE_KEY)

    expect(onChange).not.toHaveBeenCalled()
  })
})

describe('createTaskId', () => {
  test('gives a different id each time', () => {
    const ids = new Set(Array.from({ length: 50 }, createTaskId))

    expect(ids.size).toBe(50)
  })

  test('still works without crypto.randomUUID', () => {
    vi.stubGlobal('crypto', {})

    const id = createTaskId()

    expect(typeof id).toBe('string')
    expect(id).not.toBe('')
    expect(createTaskId()).not.toBe(id)
  })
})
