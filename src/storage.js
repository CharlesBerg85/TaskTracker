import { addDays, isDue, toDateKey } from './dueDate'

// Tasks live in the browser's localStorage under one versioned key.
// Bump the version in the key when the stored shape changes.
// v2 added `done`.
export const STORAGE_KEY = 'tasktracker.tasks.v2'

// Keys of earlier versions, newest first. Tasks found under one of them are
// moved to STORAGE_KEY the first time they are loaded.
export const OLD_STORAGE_KEYS = ['tasktracker.tasks.v1']

// Shown on the first visit only. Once anything is stored under the key,
// even an empty list, the samples never come back. Their due dates are set
// from the day of that first visit.
export const createSampleTasks = (now = new Date()) => {
  const today = toDateKey(now)
  return [
    { id: 'sample-1', text: 'Water the lettuce', day: '', due: `${today}T08:00`, reminder: true, done: false },
    { id: 'sample-2', text: 'Book a dentist appointment', day: '', due: addDays(today, 1), reminder: false, done: false },
    { id: 'sample-3', text: 'Use the bell to turn a reminder on or off', day: '', due: '', reminder: false, done: false },
  ]
}

// Reading `window.localStorage` itself can throw (blocked cookies, sandboxed
// frames), so every access goes through here.
const getStorage = () => {
  try {
    return globalThis.localStorage ?? null
  } catch {
    return null
  }
}

const isId = (id) =>
  (typeof id === 'string' && id !== '') || Number.isFinite(id)

// Keep only entries that look like tasks, and fill in the optional fields.
// `due` is the due date (see dueDate.js). `day` is the free text that tasks
// saved before due dates had instead; it is kept so they still show it.
// Tasks saved before `done` existed load as not done.
const cleanTasks = (value) => {
  if (!Array.isArray(value)) return []

  const seen = new Set()
  const tasks = []
  for (const item of value) {
    if (item === null || typeof item !== 'object') continue
    if (!isId(item.id) || typeof item.text !== 'string') continue
    if (seen.has(item.id)) continue
    seen.add(item.id)
    tasks.push({
      id: item.id,
      text: item.text,
      day: typeof item.day === 'string' ? item.day : '',
      due: isDue(item.due) ? item.due : '',
      reminder: item.reminder === true,
      done: item.done === true,
    })
  }
  return tasks
}

// Moves the tasks of an earlier version to STORAGE_KEY. Returns them, or null
// when no earlier version holds a readable list. The old key is removed only
// once the tasks are safely written under the new one, so a failed write
// (storage full) or an unreadable old value never loses anything.
const migrateOldTasks = (storage) => {
  for (const key of OLD_STORAGE_KEYS) {
    let tasks
    try {
      const raw = storage.getItem(key)
      if (raw === null) continue
      const parsed = JSON.parse(raw)
      if (!Array.isArray(parsed)) continue
      tasks = cleanTasks(parsed)
    } catch {
      continue
    }

    if (saveTasks(tasks)) {
      try {
        storage.removeItem(key)
      } catch {
        // The copy under the new key is what counts.
      }
    }
    return tasks
  }
  return null
}

// Returns the stored tasks. Never throws:
// - tasks from an earlier version: moves them to the current key, returns them
// - nothing stored yet: stores and returns the sample tasks
// - storage unavailable: returns the sample tasks, kept in memory only
// - unparsable JSON or a wrong shape: returns what can be salvaged, or []
export const loadTasks = () => {
  const storage = getStorage()
  if (!storage) return createSampleTasks()

  let raw
  try {
    raw = storage.getItem(STORAGE_KEY)
  } catch {
    return createSampleTasks()
  }

  if (raw === null) {
    const migrated = migrateOldTasks(storage)
    if (migrated) return migrated

    const tasks = createSampleTasks()
    saveTasks(tasks)
    return tasks
  }

  try {
    return cleanTasks(JSON.parse(raw))
  } catch {
    return []
  }
}

// Returns true when the tasks were written, false when storage is missing,
// full or blocked. Never throws.
export const saveTasks = (tasks) => {
  const storage = getStorage()
  if (!storage) return false

  try {
    storage.setItem(STORAGE_KEY, JSON.stringify(tasks))
    return true
  } catch {
    return false
  }
}

// Calls `onChange` with the fresh list when another tab changes the stored
// tasks, so two open tabs do not overwrite each other's work. The browser only
// fires `storage` in the tabs that did not make the change. Returns a function
// that stops listening.
export const subscribeToTasks = (onChange) => {
  const onStorage = (event) => {
    // `key` is null when the other tab cleared all of localStorage.
    if (event.key === STORAGE_KEY || event.key === null) onChange(loadTasks())
  }

  globalThis.addEventListener?.('storage', onStorage)
  return () => globalThis.removeEventListener?.('storage', onStorage)
}

// `crypto.randomUUID` only exists in secure contexts (https and localhost).
export const createTaskId = () =>
  globalThis.crypto?.randomUUID?.() ??
  `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`
