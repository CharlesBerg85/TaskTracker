import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest'
import {
  SAMPLE_TASKS,
  STORAGE_KEY,
  createTaskId,
  loadTasks,
  saveTasks,
  subscribeToTasks,
} from './storage'

beforeEach(() => {
  localStorage.clear()
})

afterEach(() => {
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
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
      { id: 'a', text: 'Plant basil', day: 'Monday', reminder: true },
      { id: 7, text: 'Thin the carrots', day: '', reminder: false },
    ]

    expect(saveTasks(tasks)).toBe(true)
    expect(loadTasks()).toEqual(tasks)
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
      { id: 'ok', text: 'Keep me', day: 'Today', reminder: true },
      { id: 2, text: 'Fill my blanks', day: '', reminder: false },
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
    const tasks = [{ id: 'a', text: 'Plant basil', day: '', reminder: false }]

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
