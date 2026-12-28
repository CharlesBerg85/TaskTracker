import { useEffect, useRef, useState } from 'react'
import {
  BrowserRouter as Router,
  Navigate,
  Route,
  Routes,
} from 'react-router-dom'
import Header from './components/Header'
import Footer from './components/Footer'
import Tasks from './components/Tasks'
import AddTask from './components/AddTask'
import About from './components/About'
import UndoToast from './components/UndoToast'
import {
  createTaskId,
  loadTasks,
  saveTasks,
  subscribeToTasks,
} from './storage'

const VIEWS = [
  { key: 'active', label: 'Active' },
  { key: 'done', label: 'Done' },
]

const quote = (text) => `\u201c${text}\u201d`

const App = () => {
  const [showAddTask, setShowAddTask] = useState(false)
  const [tasks, setTasks] = useState(loadTasks)
  const [view, setView] = useState('active')
  const [editingId, setEditingId] = useState(null)
  const [saveFailed, setSaveFailed] = useState(false)
  // The message shown after a delete: { id, message, canUndo, removed }.
  // `removed` holds each deleted task with the place it had in the list.
  const [toast, setToast] = useState(null)
  const toastCount = useRef(0)
  // Set to { id, selector } to move the keyboard focus to the first match of
  // `selector` in that task's row. It is done from here, not from the row,
  // because a row that changes group is built anew and forgets what it was
  // doing.
  const [focusTask, setFocusTask] = useState(null)

  // Pick up changes made in another tab.
  useEffect(() => subscribeToTasks(setTasks), [])

  useEffect(() => {
    if (!focusTask) return
    // Without an id, the selector is looked up on the whole page.
    if (focusTask.id === undefined) {
      document.querySelector(focusTask.selector)?.focus()
      return
    }
    for (const row of document.querySelectorAll('[data-task-id]')) {
      if (row.dataset.taskId === String(focusTask.id)) {
        row.querySelector(focusTask.selector)?.focus()
        return
      }
    }
  }, [focusTask])

  // Every change goes to state and to localStorage together. When the write
  // fails the change still shows, with a notice that it will not last.
  const commitTasks = (nextTasks) => {
    setTasks(nextTasks)
    setSaveFailed(!saveTasks(nextTasks))
  }

  const showToast = (message, removed = []) => {
    toastCount.current += 1
    setToast({
      id: toastCount.current,
      message,
      canUndo: removed.length > 0,
      removed,
    })
  }

  const changeTask = (id, change) => {
    commitTasks(
      tasks.map((task) => (task.id === id ? { ...task, ...change(task) } : task))
    )
  }

  // Add Task
  const addTask = (task) => {
    commitTasks([
      ...tasks,
      { ...task, day: '', done: false, id: createTaskId() },
    ])
    setView('active')
  }

  // Removes the tasks `isRemoved` picks and offers to undo it. A toast that
  // is still showing is replaced: only the latest removal can be undone, and
  // the one before it becomes final.
  const removeTasks = (isRemoved, describe) => {
    const removed = []
    tasks.forEach((task, index) => {
      if (isRemoved(task)) removed.push({ task, index })
    })
    if (removed.length === 0) return

    commitTasks(tasks.filter((task) => !isRemoved(task)))
    showToast(describe(removed), removed)
  }

  // Delete Task
  const deleteTask = (id) => {
    removeTasks(
      (task) => task.id === id,
      ([{ task }]) => `Deleted ${quote(task.text)}.`
    )
  }

  const clearDone = () => {
    removeTasks(
      (task) => task.done,
      (removed) =>
        removed.length === 1
          ? 'Cleared 1 done task.'
          : `Cleared ${removed.length} done tasks.`
    )
  }

  // Puts the removed tasks back where they were. The list may have changed
  // since (another tab), so a task whose id is back already is left alone.
  const undoRemove = (toastId) => {
    if (!toast || toast.id !== toastId || !toast.canUndo) return

    const nextTasks = [...tasks]
    const restored = []
    for (const { task, index } of toast.removed) {
      if (nextTasks.some((other) => other.id === task.id)) continue
      nextTasks.splice(Math.min(index, nextTasks.length), 0, task)
      restored.push(task)
    }

    if (restored.length === 0) {
      setToast(null)
      return
    }
    commitTasks(nextTasks)
    showToast(
      restored.length === 1
        ? `Restored ${quote(restored[0].text)}.`
        : `Restored ${restored.length} tasks.`
    )
    setFocusTask({ id: restored[0].id, selector: 'input, button' })
  }

  const expireToast = (toastId) => {
    setToast((current) => (current?.id === toastId ? null : current))
  }

  // Toggle Reminder
  const toggleReminder = (id) => {
    changeTask(id, (task) => ({ reminder: !task.reminder }))
  }

  // A task that changes between done and not done leaves the view it is in,
  // and would take the keyboard focus with it. The focus goes to the row after
  // it, or the one before, or to the view button when it was the only row.
  const toggleDone = (id) => {
    const rows = [...document.querySelectorAll('[data-task-id]')]
    const index = rows.findIndex((row) => row.dataset.taskId === String(id))
    const neighbour = rows[index + 1] ?? rows[index - 1]

    changeTask(id, (task) => ({ done: !task.done }))
    setFocusTask(
      index !== -1 && neighbour
        ? { id: neighbour.dataset.taskId, selector: 'input, button' }
        : { selector: ".views [aria-pressed='true']" }
    )
  }

  // Save an edited task. Once a task has a real due date, the free text it
  // had before due dates existed is dropped, so it cannot come back later.
  const saveTask = (id, { text, due, reminder }) => {
    changeTask(id, (task) => ({
      text,
      due,
      reminder,
      day: due ? '' : task.day,
    }))
    closeEdit(id)
  }

  // When the edit form closes, the keyboard goes back to the Edit button.
  const closeEdit = (id) => {
    setEditingId(null)
    setFocusTask({ id, selector: '[data-edit]' })
  }

  const changeView = (nextView) => {
    setView(nextView)
    setEditingId(null)
  }

  const doneCount = tasks.filter((task) => task.done).length
  const counts = { active: tasks.length - doneCount, done: doneCount }
  const shown = tasks.filter((task) => task.done === (view === 'done'))

  let emptyMessage = 'No done tasks yet.'
  if (view === 'active') {
    emptyMessage =
      tasks.length === 0
        ? 'No tasks yet. Use Add to make one.'
        : 'Nothing left to do.'
  }

  return (
    <Router>
      <div className='container'>
        <Header
          onAdd={() => setShowAddTask(!showAddTask)}
          showAdd={showAddTask}
        />
        <Routes>
          <Route
            path='/'
            element={
              <>
                {saveFailed && (
                  <p className='save-notice' role='alert'>
                    Your changes could not be saved in this browser. They will
                    be gone when this page is closed or reloaded.
                  </p>
                )}
                {showAddTask && <AddTask onAdd={addTask} />}
                <div className='views' role='group' aria-label='Show tasks'>
                  {VIEWS.map(({ key, label }) => (
                    <button
                      key={key}
                      type='button'
                      className='chip'
                      aria-pressed={view === key}
                      onClick={() => changeView(key)}
                    >
                      {label} ({counts[key]})
                    </button>
                  ))}
                  {view === 'done' && doneCount > 0 && (
                    <button
                      type='button'
                      className='chip chip-clear'
                      onClick={clearDone}
                    >
                      Clear done
                    </button>
                  )}
                </div>
                {shown.length > 0 ? (
                  <Tasks
                    tasks={shown}
                    grouped={view === 'active'}
                    editingId={editingId}
                    onDelete={deleteTask}
                    onToggle={toggleReminder}
                    onToggleDone={toggleDone}
                    onEdit={setEditingId}
                    onSave={saveTask}
                    onCancelEdit={closeEdit}
                  />
                ) : (
                  <p className='empty'>{emptyMessage}</p>
                )}
                <UndoToast
                  toast={toast}
                  onUndo={undoRemove}
                  onExpire={expireToast}
                />
              </>
            }
          />
          <Route path='/about' element={<About />} />
          <Route path='*' element={<Navigate to='/' replace />} />
        </Routes>
        <Footer />
      </div>
    </Router>
  )
}

export default App
