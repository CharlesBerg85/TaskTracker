import { readFileSync } from 'node:fs'
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest'
import App from './App'
import { version } from '../package.json'
import { TOAST_MS } from './components/UndoToast'
import { OLD_STORAGE_KEYS, STORAGE_KEY, createSampleTasks } from './storage'

const storeTasks = (tasks) =>
  localStorage.setItem(STORAGE_KEY, JSON.stringify(tasks))

const storedTasks = () => JSON.parse(localStorage.getItem(STORAGE_KEY))

const taskRow = (text) => screen.getByText(text).closest('.task')

const deleteButton = (text) =>
  screen.getByRole('button', { name: `Delete ${text}` })

const reminderButton = (text) =>
  screen.getByRole('button', { name: `Reminder for ${text}` })

const doneBox = (text) =>
  screen.getByRole('checkbox', { name: `Mark ${text} done` })

const editButton = (text) =>
  screen.getByRole('button', { name: `Edit ${text}` })

const editForm = (text) =>
  within(screen.getByRole('form', { name: `Edit ${text}` }))

const viewButton = (label) =>
  screen.getByRole('button', { name: new RegExp(`^${label} \\(\\d+\\)$`) })

const showView = (label) => fireEvent.click(viewButton(label))

const undoButton = () => screen.getByRole('button', { name: 'Undo' })

const toastRegion = () => screen.getByRole('status')

// The task names in the order they are on the page.
const shownTasks = () =>
  screen.getAllByRole('heading', { level: 3 }).map((h3) => h3.textContent)

// Group headings and task names in page order, e.g. ['# Today', 'Plant basil'].
const shownList = () =>
  [...document.querySelectorAll('h2.group-title, .task h3')].map((el) =>
    el.tagName === 'H2' ? `# ${el.textContent}` : el.textContent
  )

const wait = (ms) =>
  act(() => {
    vi.advanceTimersByTime(ms)
  })

const openForm = () =>
  fireEvent.click(screen.getByRole('button', { name: 'Add' }))

const typeTask = (text) =>
  fireEvent.change(screen.getByLabelText('Task'), { target: { value: text } })

const save = () =>
  fireEvent.click(screen.getByRole('button', { name: 'Save Task' }))

// Unmount and mount again: the nearest thing to a page reload in jsdom.
const remount = (view) => {
  view.unmount()
  return render(<App />)
}

const plain = (text) => ({
  text,
  day: '',
  due: '',
  reminder: false,
  done: false,
})

let SAMPLE_TASKS

beforeEach(() => {
  // A fixed clock: Monday, December 28th 2026, 10:00 local time.
  vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] })
  vi.setSystemTime(new Date(2026, 11, 28, 10, 0))
  SAMPLE_TASKS = createSampleTasks()
  localStorage.clear()
  window.history.pushState({}, '', '/')
  vi.stubGlobal('fetch', vi.fn())
  vi.stubGlobal('alert', vi.fn())
})

afterEach(() => {
  vi.useRealTimers()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('storage', () => {
  test('first visit shows the header and the sample tasks, with no network call', () => {
    render(<App />)

    expect(
      screen.getByRole('heading', { name: 'Task Tracker' })
    ).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
    for (const task of SAMPLE_TASKS) {
      expect(screen.getByText(task.text)).toBeInTheDocument()
    }
    expect(screen.getByText('Today 8:00 AM')).toBeInTheDocument()
    expect(screen.getByText('Tomorrow')).toBeInTheDocument()
    expect(fetch).not.toHaveBeenCalled()
  })

  test('shows the stored tasks instead of the samples', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])

    render(<App />)

    expect(screen.getByText('Plant basil')).toBeInTheDocument()
    expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
  })

  test('an added task is still there after a remount', () => {
    storeTasks([])
    const view = render(<App />)

    openForm()
    typeTask('Plant basil')
    fireEvent.change(screen.getByLabelText('Date'), {
      target: { value: '2027-01-04' },
    })
    fireEvent.change(screen.getByLabelText('Time (optional)'), {
      target: { value: '15:00' },
    })
    fireEvent.click(screen.getByRole('checkbox', { name: 'Set Reminder' }))
    save()

    expect(screen.getByText('Plant basil')).toBeInTheDocument()
    expect(screen.getByText('Mon, Jan 4 3:00 PM')).toBeInTheDocument()

    remount(view)

    expect(screen.getByText('Plant basil')).toBeInTheDocument()
    expect(screen.getByText('Mon, Jan 4 3:00 PM')).toBeInTheDocument()
    expect(taskRow('Plant basil')).toHaveClass('reminder')
    expect(storedTasks()[0]).toMatchObject({
      text: 'Plant basil',
      due: '2027-01-04T15:00',
      reminder: true,
    })
  })

  test('added tasks get ids of their own', () => {
    storeTasks([])
    render(<App />)

    openForm()
    for (const text of ['First', 'Second']) {
      typeTask(text)
      save()
    }

    const [first, second] = storedTasks()
    expect(first.id).toBeTruthy()
    expect(second.id).toBeTruthy()
    expect(first.id).not.toBe(second.id)
  })

  test('a deleted task stays deleted after a remount', () => {
    storeTasks([
      { id: 'a', ...plain('Plant basil') },
      { id: 'b', ...plain('Thin the carrots') },
    ])
    const view = render(<App />)

    fireEvent.click(deleteButton('Plant basil'))

    expect(screen.queryByText('Plant basil')).not.toBeInTheDocument()

    remount(view)

    expect(screen.queryByText('Plant basil')).not.toBeInTheDocument()
    expect(screen.getByText('Thin the carrots')).toBeInTheDocument()
  })

  test('deleting the last task leaves the empty message, not the samples, after a remount', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    const view = render(<App />)

    fireEvent.click(deleteButton('Plant basil'))
    remount(view)

    expect(screen.getByText(/No tasks yet/)).toBeInTheDocument()
    expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
  })

  test('a toggled reminder is kept after a remount', () => {
    storeTasks([
      { id: 'a', ...plain('Plant basil') },
      { id: 'b', ...plain('Thin the carrots') },
    ])
    let view = render(<App />)

    fireEvent.click(reminderButton('Plant basil'))

    expect(taskRow('Plant basil')).toHaveClass('reminder')

    view = remount(view)

    expect(taskRow('Plant basil')).toHaveClass('reminder')
    expect(taskRow('Thin the carrots')).not.toHaveClass('reminder')

    fireEvent.click(reminderButton('Plant basil'))
    view = remount(view)

    expect(taskRow('Plant basil')).not.toHaveClass('reminder')
  })

  test('a task added in another tab shows up and survives the next change here', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    // What the browser does in this tab when another tab saves.
    storeTasks([
      { id: 'a', ...plain('Plant basil') },
      { id: 'b', ...plain('Thin the carrots') },
    ])
    act(() => {
      window.dispatchEvent(new StorageEvent('storage', { key: STORAGE_KEY }))
    })

    expect(screen.getByText('Thin the carrots')).toBeInTheDocument()

    fireEvent.click(deleteButton('Plant basil'))

    expect(storedTasks()).toEqual([{ id: 'b', ...plain('Thin the carrots') }])
  })

  test('corrupted storage does not crash the app', () => {
    localStorage.setItem(STORAGE_KEY, '{not json')

    render(<App />)

    expect(screen.getByText(/No tasks yet/)).toBeInTheDocument()
  })

  test('the app still works when storage is unavailable', () => {
    vi.spyOn(window, 'localStorage', 'get').mockImplementation(() => {
      throw new Error('SecurityError')
    })

    render(<App />)
    fireEvent.click(deleteButton(SAMPLE_TASKS[0].text))

    expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
    expect(screen.getByText(SAMPLE_TASKS[1].text)).toBeInTheDocument()
  })

  test('tasks saved before due dates still show their free-text day', () => {
    storeTasks([
      { id: 'a', text: 'Plant basil', day: 'Monday 9:00am', reminder: true },
      { id: 'b', text: 'Thin the carrots', day: '', reminder: false },
      { id: 'c', text: 'Stake the tomatoes', reminder: false },
    ])

    render(<App />)

    expect(
      within(taskRow('Plant basil')).getByText('Monday 9:00am')
    ).toBeInTheDocument()
    expect(taskRow('Plant basil')).toHaveClass('reminder')
    expect(taskRow('Thin the carrots').querySelector('p')).toBeNull()
    expect(taskRow('Stake the tomatoes').querySelector('p')).toBeNull()
  })
})

test('no style rule removes the focus outline', () => {
  // `.btn:focus { outline: none }` used to hide the keyboard focus ring on
  // the Add and Save Task buttons.
  const css = readFileSync('src/index.css', 'utf8')

  expect(css).toMatch(/:focus-visible/)
  expect(css).not.toMatch(/outline:\s*(none|0)\b/)
})

describe('header and routes', () => {
  test('the Add button opens the form and becomes Close, which closes it', () => {
    render(<App />)
    const add = screen.getByRole('button', { name: 'Add' })

    expect(add).toHaveAttribute('aria-expanded', 'false')
    expect(screen.queryByLabelText('Task')).not.toBeInTheDocument()

    fireEvent.click(add)

    const close = screen.getByRole('button', { name: 'Close' })
    expect(close).toHaveAttribute('aria-expanded', 'true')
    expect(screen.getByLabelText('Task')).toHaveFocus()

    fireEvent.click(close)

    expect(screen.queryByLabelText('Task')).not.toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
  })

  test('the footer link opens the About page, where there is no Add button', () => {
    render(<App />)

    fireEvent.click(screen.getByRole('link', { name: 'About' }))

    expect(screen.getByRole('heading', { name: 'About' })).toBeInTheDocument()
    expect(screen.getByText(`Version ${version}`)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Add' })).not.toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Close' })).not.toBeInTheDocument()
    expect(screen.queryByRole('link', { name: 'About' })).not.toBeInTheDocument()
    expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
  })

  test('the About page links back to the tasks', () => {
    window.history.pushState({}, '', '/about')
    render(<App />)

    fireEvent.click(screen.getByRole('link', { name: 'Back to tasks' }))

    expect(screen.getByText(SAMPLE_TASKS[0].text)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
    expect(screen.getByRole('link', { name: 'About' })).toBeInTheDocument()
  })

  test('an unknown address goes to the task list', () => {
    window.history.pushState({}, '', '/no-such-page')

    render(<App />)

    expect(window.location.pathname).toBe('/')
    expect(screen.getByText(SAMPLE_TASKS[0].text)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
  })

  test('the footer shows the current year', () => {
    render(<App />)

    expect(screen.getByText(/Copyright © 2026/)).toBeInTheDocument()
  })
})

describe('task rows', () => {
  test('delete and reminder are labelled buttons', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    expect(deleteButton('Plant basil').tagName).toBe('BUTTON')
    expect(reminderButton('Plant basil').tagName).toBe('BUTTON')
    expect(deleteButton('Plant basil')).toHaveAttribute('type', 'button')
    expect(reminderButton('Plant basil')).toHaveAttribute('type', 'button')
  })

  test('the reminder button says whether the reminder is on', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    expect(reminderButton('Plant basil')).toHaveAttribute('aria-pressed', 'false')

    fireEvent.click(reminderButton('Plant basil'))

    expect(reminderButton('Plant basil')).toHaveAttribute('aria-pressed', 'true')
    expect(storedTasks()[0].reminder).toBe(true)
  })

  test('a row without a reminder has no stray class', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    expect(taskRow('Plant basil').className).toBe('task')
  })

  test('double-clicking a row still toggles its reminder', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    fireEvent.doubleClick(taskRow('Plant basil'))

    expect(taskRow('Plant basil')).toHaveClass('reminder')
  })

  test('two quick clicks on the reminder button toggle it twice, not three times', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    // What a browser sends for a double-click on the button.
    fireEvent.click(reminderButton('Plant basil'))
    fireEvent.click(reminderButton('Plant basil'))
    fireEvent.doubleClick(reminderButton('Plant basil'))

    expect(taskRow('Plant basil')).not.toHaveClass('reminder')
  })

  test('rows keep their own buttons when an earlier row is deleted', () => {
    storeTasks([
      { id: 'a', ...plain('Plant basil') },
      { id: 'b', ...plain('Thin the carrots') },
    ])
    render(<App />)
    const carrotsRow = taskRow('Thin the carrots')

    fireEvent.click(deleteButton('Plant basil'))

    // Keyed by id, the second row is moved, not rebuilt from the first.
    expect(taskRow('Thin the carrots')).toBe(carrotsRow)
  })

  test('"Today" becomes "Yesterday" when the page stays open past midnight', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil'), due: '2026-12-28T15:00' }])
    render(<App />)

    expect(screen.getByText('Today 3:00 PM')).toBeInTheDocument()

    act(() => {
      vi.advanceTimersByTime(15 * 60 * 60 * 1000)
    })

    expect(screen.getByText('Yesterday 3:00 PM')).toBeInTheDocument()
  })
})

describe('add form', () => {
  test('saving without a task shows a message in the form, not an alert', () => {
    storeTasks([])
    render(<App />)
    openForm()

    save()

    expect(screen.getByRole('alert')).toHaveTextContent('Please add a task')
    expect(screen.getByLabelText('Task')).toHaveAttribute('aria-invalid', 'true')
    expect(screen.getByLabelText('Task')).toHaveAccessibleDescription(
      'Please add a task'
    )
    expect(screen.getByLabelText('Task')).toHaveFocus()
    expect(alert).not.toHaveBeenCalled()
    expect(storedTasks()).toEqual([])
  })

  test('a task of only spaces is not saved', () => {
    storeTasks([])
    render(<App />)
    openForm()

    typeTask('   ')
    save()

    expect(screen.getByRole('alert')).toBeInTheDocument()
    expect(storedTasks()).toEqual([])
  })

  test('the message goes away once a task is typed', () => {
    storeTasks([])
    render(<App />)
    openForm()
    save()

    typeTask('Plant basil')

    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
    expect(screen.getByLabelText('Task')).not.toHaveAttribute('aria-invalid')
  })

  test('the saved text has no spaces around it', () => {
    storeTasks([])
    render(<App />)
    openForm()

    typeTask('  Plant basil  ')
    save()

    expect(storedTasks()[0].text).toBe('Plant basil')
  })

  test.each([
    ['Today', '2026-12-28', 'Today'],
    ['Tomorrow', '2026-12-29', 'Tomorrow'],
    ['Next week', '2027-01-04', 'Mon, Jan 4'],
  ])('the %s quick pick sets the date', (label, date, shown) => {
    storeTasks([])
    render(<App />)
    openForm()
    const pick = screen.getByRole('button', { name: label })

    fireEvent.click(pick)

    expect(screen.getByLabelText('Date')).toHaveValue(date)
    expect(pick).toHaveAttribute('aria-pressed', 'true')

    typeTask('Plant basil')
    save()

    expect(storedTasks()[0].due).toBe(date)
    expect(within(taskRow('Plant basil')).getByText(shown)).toBeInTheDocument()
  })

  test('a quick pick keeps the time already chosen', () => {
    storeTasks([])
    render(<App />)
    openForm()

    fireEvent.change(screen.getByLabelText('Time (optional)'), {
      target: { value: '15:00' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Tomorrow' }))
    typeTask('Plant basil')
    save()

    expect(storedTasks()[0].due).toBe('2026-12-29T15:00')
    expect(screen.getByText('Tomorrow 3:00 PM')).toBeInTheDocument()
  })

  test('No date clears the date and the time', () => {
    storeTasks([])
    render(<App />)
    openForm()
    const noDate = screen.getByRole('button', { name: 'No date' })

    expect(noDate).toHaveAttribute('aria-pressed', 'true')

    fireEvent.click(screen.getByRole('button', { name: 'Tomorrow' }))
    fireEvent.change(screen.getByLabelText('Time (optional)'), {
      target: { value: '15:00' },
    })

    expect(noDate).toHaveAttribute('aria-pressed', 'false')

    fireEvent.click(noDate)

    expect(screen.getByLabelText('Date')).toHaveValue('')
    expect(screen.getByLabelText('Time (optional)')).toHaveValue('')

    typeTask('Plant basil')
    save()

    expect(storedTasks()[0].due).toBe('')
    expect(taskRow('Plant basil').querySelector('p')).toBeNull()
  })

  test('a time without a date means today', () => {
    storeTasks([])
    render(<App />)
    openForm()

    fireEvent.change(screen.getByLabelText('Time (optional)'), {
      target: { value: '15:00' },
    })

    expect(screen.getByLabelText('Date')).toHaveValue('2026-12-28')

    typeTask('Plant basil')
    save()

    expect(screen.getByText('Today 3:00 PM')).toBeInTheDocument()
  })

  test('a time whose date was cleared afterwards is saved for today', () => {
    storeTasks([])
    render(<App />)
    openForm()

    fireEvent.change(screen.getByLabelText('Time (optional)'), {
      target: { value: '15:00' },
    })
    fireEvent.change(screen.getByLabelText('Date'), { target: { value: '' } })
    typeTask('Plant basil')
    save()

    expect(storedTasks()[0].due).toBe('2026-12-28T15:00')
    expect(screen.getByText('Today 3:00 PM')).toBeInTheDocument()
  })

  test('the date cannot have a five-digit year, in the add form or the edit form', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)
    openForm()
    fireEvent.click(editButton('Plant basil'))

    const dates = screen.getAllByLabelText('Date')
    expect(dates).toHaveLength(2)
    for (const date of dates) expect(date).toHaveAttribute('max', '9999-12-31')
  })

  test('the form is empty again after saving', () => {
    storeTasks([])
    render(<App />)
    openForm()

    typeTask('Plant basil')
    fireEvent.click(screen.getByRole('button', { name: 'Tomorrow' }))
    fireEvent.change(screen.getByLabelText('Time (optional)'), {
      target: { value: '15:00' },
    })
    fireEvent.click(screen.getByRole('checkbox', { name: 'Set Reminder' }))
    save()

    expect(screen.getByLabelText('Task')).toHaveValue('')
    expect(screen.getByLabelText('Date')).toHaveValue('')
    expect(screen.getByLabelText('Time (optional)')).toHaveValue('')
    expect(screen.getByRole('checkbox', { name: 'Set Reminder' })).not.toBeChecked()
  })
})

describe('done', () => {
  const stored = () => [
    { id: 'a', ...plain('Plant basil') },
    { id: 'b', ...plain('Thin the carrots'), done: true },
    { id: 'c', ...plain('Stake the tomatoes') },
    { id: 'd', ...plain('Sow the peas'), done: true },
  ]

  test('the Active view is shown first, with only the tasks not done', () => {
    storeTasks(stored())
    render(<App />)

    expect(viewButton('Active')).toHaveAttribute('aria-pressed', 'true')
    expect(viewButton('Done')).toHaveAttribute('aria-pressed', 'false')
    expect(viewButton('Active')).toHaveTextContent('Active (2)')
    expect(viewButton('Done')).toHaveTextContent('Done (2)')
    expect(shownTasks()).toEqual(['Plant basil', 'Stake the tomatoes'])
  })

  test('the Done view shows only the done tasks', () => {
    storeTasks(stored())
    render(<App />)

    showView('Done')

    expect(viewButton('Done')).toHaveAttribute('aria-pressed', 'true')
    expect(shownTasks()).toEqual(['Thin the carrots', 'Sow the peas'])
    expect(taskRow('Thin the carrots')).toHaveClass('done')
    expect(doneBox('Thin the carrots')).toBeChecked()
  })

  test('the done control is a checkbox the keyboard can reach', () => {
    storeTasks(stored())
    render(<App />)
    const box = doneBox('Plant basil')

    expect(box.tagName).toBe('INPUT')
    expect(box).not.toBeChecked()
    expect(box).toBeEnabled()
    expect(box).not.toHaveAttribute('tabindex')
  })

  test('marking a task done moves it to the Done view, and it stays there after a remount', () => {
    storeTasks(stored())
    const view = render(<App />)

    fireEvent.click(doneBox('Plant basil'))

    expect(shownTasks()).toEqual(['Stake the tomatoes'])
    expect(viewButton('Done')).toHaveTextContent('Done (3)')
    expect(storedTasks()[0]).toEqual({ id: 'a', ...plain('Plant basil'), done: true })

    remount(view)

    expect(shownTasks()).toEqual(['Stake the tomatoes'])
    showView('Done')
    expect(shownTasks()).toEqual(['Plant basil', 'Thin the carrots', 'Sow the peas'])
  })

  describe('the focus after a task leaves the view', () => {
    const three = () => [
      { id: 'a', ...plain('Plant basil') },
      { id: 7, ...plain('Thin the carrots') },
      { id: 'c', ...plain('Stake the tomatoes') },
    ]

    test('goes to the next task', () => {
      storeTasks(three())
      render(<App />)

      fireEvent.click(doneBox('Plant basil'))

      expect(doneBox('Thin the carrots')).toHaveFocus()
    })

    test('goes to the task before when it was the last one', () => {
      storeTasks(three())
      render(<App />)

      fireEvent.click(doneBox('Stake the tomatoes'))

      expect(doneBox('Thin the carrots')).toHaveFocus()
    })

    test('follows the order on the page, not the stored order', () => {
      storeTasks([
        { id: 'a', ...plain('Later'), due: '2027-01-04' },
        { id: 'b', ...plain('No date') },
        { id: 'c', ...plain('Sooner'), due: '2026-12-29' },
      ])
      render(<App />)

      fireEvent.click(doneBox('Sooner'))

      expect(doneBox('Later')).toHaveFocus()
    })

    test('goes to the view button when it was the only one', () => {
      storeTasks([{ id: 'a', ...plain('Plant basil') }])
      render(<App />)

      fireEvent.click(doneBox('Plant basil'))

      expect(viewButton('Active')).toHaveFocus()

      showView('Done')
      fireEvent.click(doneBox('Plant basil'))

      expect(viewButton('Done')).toHaveFocus()
    })
  })

  test('unticking a done task moves it back to Active', () => {
    storeTasks(stored())
    const view = render(<App />)
    showView('Done')

    fireEvent.click(doneBox('Sow the peas'))

    expect(shownTasks()).toEqual(['Thin the carrots'])
    expect(storedTasks()[3].done).toBe(false)

    remount(view)

    expect(shownTasks()).toEqual(['Plant basil', 'Stake the tomatoes', 'Sow the peas'])
  })

  test('a done task keeps its reminder and its due date', () => {
    storeTasks([
      { id: 'a', ...plain('Plant basil'), due: '2026-12-29T15:00', reminder: true },
    ])
    render(<App />)

    fireEvent.click(doneBox('Plant basil'))
    showView('Done')

    expect(taskRow('Plant basil')).toHaveClass('reminder', 'done')
    expect(screen.getByText('Tomorrow 3:00 PM')).toBeInTheDocument()
  })

  test('double-clicking the checkbox does not toggle the reminder', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    fireEvent.doubleClick(doneBox('Plant basil'))

    expect(storedTasks()[0].reminder).toBe(false)
  })

  test('Clear done is offered only in the Done view, and only with done tasks', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    expect(screen.queryByRole('button', { name: 'Clear done' })).not.toBeInTheDocument()

    showView('Done')

    expect(screen.queryByRole('button', { name: 'Clear done' })).not.toBeInTheDocument()
    expect(screen.getByText('No done tasks yet.')).toBeInTheDocument()

    showView('Active')
    fireEvent.click(doneBox('Plant basil'))

    expect(screen.getByText('Nothing left to do.')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Clear done' })).not.toBeInTheDocument()

    showView('Done')

    expect(screen.getByRole('button', { name: 'Clear done' })).toBeInTheDocument()
  })

  test('Clear done removes the done tasks only, and they stay gone after a remount', () => {
    storeTasks(stored())
    const view = render(<App />)
    showView('Done')

    fireEvent.click(screen.getByRole('button', { name: 'Clear done' }))

    expect(screen.getByText('No done tasks yet.')).toBeInTheDocument()
    expect(toastRegion()).toHaveTextContent('Cleared 2 done tasks.')
    expect(storedTasks().map((task) => task.id)).toEqual(['a', 'c'])

    remount(view)

    expect(shownTasks()).toEqual(['Plant basil', 'Stake the tomatoes'])
    expect(viewButton('Done')).toHaveTextContent('Done (0)')
  })

  test('Undo after Clear done puts every task back in its place', () => {
    storeTasks(stored())
    render(<App />)
    showView('Done')
    fireEvent.click(screen.getByRole('button', { name: 'Clear done' }))

    fireEvent.click(undoButton())

    expect(storedTasks()).toEqual(stored())
    expect(shownTasks()).toEqual(['Thin the carrots', 'Sow the peas'])
    expect(toastRegion()).toHaveTextContent('Restored 2 tasks.')
  })

  test('clearing a single done task says so', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil'), done: true }])
    render(<App />)
    showView('Done')

    fireEvent.click(screen.getByRole('button', { name: 'Clear done' }))

    expect(toastRegion()).toHaveTextContent('Cleared 1 done task.')
  })

  test('a task added from the Done view shows up in the Active view', () => {
    storeTasks(stored())
    render(<App />)
    showView('Done')

    openForm()
    typeTask('Weed the beds')
    save()

    expect(viewButton('Active')).toHaveAttribute('aria-pressed', 'true')
    expect(screen.getByText('Weed the beds')).toBeInTheDocument()
    expect(storedTasks()[4]).toMatchObject({ text: 'Weed the beds', done: false })
  })

  test('a task marked done in another tab leaves the Active view here', () => {
    storeTasks(stored())
    render(<App />)

    storeTasks(stored().map((task) => ({ ...task, done: true })))
    act(() => {
      window.dispatchEvent(new StorageEvent('storage', { key: STORAGE_KEY }))
    })

    expect(screen.getByText('Nothing left to do.')).toBeInTheDocument()
    expect(viewButton('Done')).toHaveTextContent('Done (4)')
  })
})

describe('tasks from the version before', () => {
  test('are all shown, not done, and kept under the new key', () => {
    localStorage.setItem(
      OLD_STORAGE_KEYS[0],
      JSON.stringify([
        { id: 'a', text: 'Plant basil', day: '', due: '2026-12-29', reminder: true },
        { id: 'b', text: 'Thin the carrots', day: 'Monday 9:00am', reminder: false },
      ])
    )

    const view = render(<App />)

    expect(shownTasks()).toEqual(['Plant basil', 'Thin the carrots'])
    expect(viewButton('Done')).toHaveTextContent('Done (0)')
    expect(taskRow('Plant basil')).toHaveClass('reminder')

    fireEvent.click(doneBox('Plant basil'))
    remount(view)

    expect(shownTasks()).toEqual(['Thin the carrots'])
    expect(storedTasks()).toHaveLength(2)
    expect(localStorage.getItem(OLD_STORAGE_KEYS[0])).toBeNull()
  })
})

describe('sorting', () => {
  test('active tasks are grouped Overdue, Today, Upcoming, No date, soonest first', () => {
    storeTasks([
      { id: 'a', ...plain('No date one') },
      { id: 'b', ...plain('Next week'), due: '2027-01-04' },
      { id: 'c', ...plain('This afternoon'), due: '2026-12-28T15:00' },
      { id: 'd', ...plain('Last week'), due: '2026-12-21' },
      { id: 'e', ...plain('Tomorrow early'), due: '2026-12-29T07:00' },
      { id: 'f', ...plain('This morning'), due: '2026-12-28T08:00' },
      { id: 'g', ...plain('Yesterday'), due: '2026-12-27T18:00' },
      { id: 'h', ...plain('No date two') },
    ])

    render(<App />)

    expect(shownList()).toEqual([
      '# Overdue',
      'Last week',
      'Yesterday',
      '# Today',
      'This morning',
      'This afternoon',
      '# Upcoming',
      'Tomorrow early',
      'Next week',
      '# No date',
      'No date one',
      'No date two',
    ])
  })

  test('each group is a labelled region with a heading', () => {
    storeTasks([
      { id: 'a', ...plain('Plant basil'), due: '2026-12-28' },
      { id: 'b', ...plain('Thin the carrots') },
    ])
    render(<App />)

    const today = screen.getByRole('region', { name: 'Today' })
    expect(within(today).getByText('Plant basil')).toBeInTheDocument()
    expect(within(today).queryByText('Thin the carrots')).not.toBeInTheDocument()
    expect(
      screen.getAllByRole('heading', { level: 2 }).map((h2) => h2.textContent)
    ).toEqual(['Today', 'No date'])
  })

  test('a task with only the old free-text day is under No date', () => {
    storeTasks([
      { id: 'a', text: 'Plant basil', day: 'Monday 9:00am', reminder: false },
      { id: 'b', ...plain('Thin the carrots'), due: '2026-12-30' },
    ])
    render(<App />)

    expect(shownList()).toEqual([
      '# Upcoming',
      'Thin the carrots',
      '# No date',
      'Plant basil',
    ])
    expect(screen.getByText('Monday 9:00am')).toBeInTheDocument()
  })

  test('the order on the page does not change the stored order', () => {
    const tasks = [
      { id: 'a', ...plain('Later'), due: '2027-01-04' },
      { id: 'b', ...plain('Sooner'), due: '2026-12-29' },
    ]
    storeTasks(tasks)
    render(<App />)

    expect(shownTasks()).toEqual(['Sooner', 'Later'])

    fireEvent.click(reminderButton('Later'))

    expect(storedTasks().map((task) => task.id)).toEqual(['a', 'b'])
  })

  test('a task due today is overdue once the page stays open past midnight', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil'), due: '2026-12-28T15:00' }])
    render(<App />)

    expect(shownList()).toEqual(['# Today', 'Plant basil'])

    wait(15 * 60 * 60 * 1000)

    expect(shownList()).toEqual(['# Overdue', 'Plant basil'])
  })

  test('a new task goes straight into its group', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil'), due: '2027-01-04' }])
    render(<App />)
    openForm()

    typeTask('Thin the carrots')
    fireEvent.click(screen.getByRole('button', { name: 'Tomorrow' }))
    save()

    expect(shownTasks()).toEqual(['Thin the carrots', 'Plant basil'])
  })

  test('the Done view is one list without group headings', () => {
    storeTasks([
      { id: 'a', ...plain('Plant basil'), due: '2027-01-04', done: true },
      { id: 'b', ...plain('Thin the carrots'), due: '2026-12-20', done: true },
    ])
    render(<App />)

    showView('Done')

    expect(shownList()).toEqual(['Plant basil', 'Thin the carrots'])
  })
})

describe('editing', () => {
  const stored = () => [
    { id: 'a', ...plain('Plant basil'), due: '2026-12-29T15:00', reminder: true },
    { id: 'b', ...plain('Thin the carrots') },
  ]

  test('Edit opens a form filled in with the task', () => {
    storeTasks(stored())
    render(<App />)

    fireEvent.click(editButton('Plant basil'))

    const form = editForm('Plant basil')
    expect(form.getByLabelText('Task')).toHaveValue('Plant basil')
    expect(form.getByLabelText('Task')).toHaveFocus()
    expect(form.getByLabelText('Date')).toHaveValue('2026-12-29')
    expect(form.getByLabelText('Time (optional)')).toHaveValue('15:00')
    expect(form.getByRole('checkbox', { name: 'Set Reminder' })).toBeChecked()
    expect(form.getByRole('button', { name: 'Tomorrow' })).toHaveAttribute(
      'aria-pressed',
      'true'
    )
    // The other row is still a row.
    expect(editButton('Thin the carrots')).toBeInTheDocument()
  })

  test('saving changes the text, the due date and the reminder, and they survive a remount', () => {
    storeTasks(stored())
    const view = render(<App />)
    fireEvent.click(editButton('Plant basil'))
    const form = editForm('Plant basil')

    fireEvent.change(form.getByLabelText('Task'), {
      target: { value: '  Plant more basil ' },
    })
    fireEvent.click(form.getByRole('button', { name: 'Next week' }))
    fireEvent.change(form.getByLabelText('Time (optional)'), {
      target: { value: '09:30' },
    })
    fireEvent.click(form.getByRole('checkbox', { name: 'Set Reminder' }))
    fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

    expect(screen.queryByRole('form')).not.toBeInTheDocument()
    expect(screen.getByText('Mon, Jan 4 9:30 AM')).toBeInTheDocument()
    expect(storedTasks()[0]).toEqual({
      id: 'a',
      text: 'Plant more basil',
      day: '',
      due: '2027-01-04T09:30',
      reminder: false,
      done: false,
    })

    remount(view)

    expect(taskRow('Plant more basil')).not.toHaveClass('reminder')
    expect(screen.getByText('Mon, Jan 4 9:30 AM')).toBeInTheDocument()
    expect(screen.queryByText('Plant basil')).not.toBeInTheDocument()
  })

  test('No date removes the due date, and the task moves to No date', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Plant basil'))
    const form = editForm('Plant basil')

    fireEvent.click(form.getByRole('button', { name: 'No date' }))
    fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

    expect(storedTasks()[0].due).toBe('')
    expect(shownList()).toEqual(['# No date', 'Plant basil', 'Thin the carrots'])
  })

  test('after saving, the focus is back on the Edit button', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Thin the carrots'))

    fireEvent.click(
      editForm('Thin the carrots').getByRole('button', { name: 'Save Changes' })
    )

    expect(editButton('Thin the carrots')).toHaveFocus()
  })

  test('the focus is back on the Edit button when the task moved to another group', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Thin the carrots'))
    const form = editForm('Thin the carrots')

    fireEvent.click(form.getByRole('button', { name: 'Today' }))
    fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

    expect(shownList()).toEqual([
      '# Today',
      'Thin the carrots',
      '# Upcoming',
      'Plant basil',
    ])
    expect(editButton('Thin the carrots')).toHaveFocus()
  })

  test('Cancel leaves the task as it was and gives the focus back', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Plant basil'))
    const form = editForm('Plant basil')

    fireEvent.change(form.getByLabelText('Task'), { target: { value: 'Changed' } })
    fireEvent.click(form.getByRole('button', { name: 'Cancel' }))

    expect(screen.queryByRole('form')).not.toBeInTheDocument()
    expect(storedTasks()).toEqual(stored())
    expect(editButton('Plant basil')).toHaveFocus()
  })

  test('Escape cancels too', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Plant basil'))
    const form = editForm('Plant basil')

    fireEvent.change(form.getByLabelText('Task'), { target: { value: 'Changed' } })
    fireEvent.keyDown(form.getByLabelText('Task'), { key: 'Escape' })

    expect(screen.queryByRole('form')).not.toBeInTheDocument()
    expect(storedTasks()).toEqual(stored())
    expect(editButton('Plant basil')).toHaveFocus()
  })

  test('an empty task is not saved: the form stays open with a message', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Plant basil'))
    const form = editForm('Plant basil')

    fireEvent.change(form.getByLabelText('Task'), { target: { value: '   ' } })
    fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

    expect(form.getByRole('alert')).toHaveTextContent('Please add a task')
    expect(form.getByLabelText('Task')).toHaveFocus()
    expect(storedTasks()).toEqual(stored())
  })

  test('only one task is edited at a time', () => {
    storeTasks(stored())
    render(<App />)

    fireEvent.click(editButton('Plant basil'))
    fireEvent.click(editButton('Thin the carrots'))

    expect(screen.getAllByRole('form')).toHaveLength(1)
    expect(editForm('Thin the carrots').getByLabelText('Task')).toHaveValue(
      'Thin the carrots'
    )
    expect(editButton('Plant basil')).toBeInTheDocument()
  })

  test('the add form and the edit form can be open together', () => {
    storeTasks(stored())
    render(<App />)
    openForm()
    fireEvent.click(editButton('Thin the carrots'))
    const form = editForm('Thin the carrots')

    const inputs = screen.getAllByLabelText('Task')
    expect(inputs).toHaveLength(2)
    expect(inputs[0].id).not.toBe(inputs[1].id)

    fireEvent.change(form.getByLabelText('Task'), { target: { value: 'Thin the beets' } })
    fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

    expect(storedTasks()).toHaveLength(2)
    expect(storedTasks()[1].text).toBe('Thin the beets')
  })

  test('double-clicking inside the edit form does not toggle the reminder', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Thin the carrots'))

    fireEvent.doubleClick(editForm('Thin the carrots').getByText('Due'))

    expect(storedTasks()).toEqual(stored())
  })

  test('a done task can be edited and stays done', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil'), done: true }])
    render(<App />)
    showView('Done')
    fireEvent.click(editButton('Plant basil'))
    const form = editForm('Plant basil')

    fireEvent.change(form.getByLabelText('Task'), { target: { value: 'Plant mint' } })
    fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

    expect(storedTasks()[0]).toMatchObject({ text: 'Plant mint', done: true })
    expect(shownTasks()).toEqual(['Plant mint'])
  })

  test('switching the view closes the edit form without saving', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(editButton('Plant basil'))

    showView('Done')
    showView('Active')

    expect(screen.queryByRole('form')).not.toBeInTheDocument()
    expect(storedTasks()).toEqual(stored())
  })

  describe('a task with the old free-text day', () => {
    const old = () => [
      { id: 'a', text: 'Plant basil', day: 'Monday 9:00am', due: '', reminder: false, done: false },
    ]

    test('keeps its day when it is saved without a due date', () => {
      storeTasks(old())
      render(<App />)
      fireEvent.click(editButton('Plant basil'))
      const form = editForm('Plant basil')

      fireEvent.change(form.getByLabelText('Task'), { target: { value: 'Plant mint' } })
      fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

      expect(storedTasks()[0]).toMatchObject({ text: 'Plant mint', day: 'Monday 9:00am' })
      expect(screen.getByText('Monday 9:00am')).toBeInTheDocument()
    })

    test('swaps its day for the due date it is given', () => {
      storeTasks(old())
      render(<App />)
      fireEvent.click(editButton('Plant basil'))
      const form = editForm('Plant basil')

      fireEvent.click(form.getByRole('button', { name: 'Tomorrow' }))
      fireEvent.click(form.getByRole('button', { name: 'Save Changes' }))

      expect(storedTasks()[0]).toMatchObject({ day: '', due: '2026-12-29' })
      expect(screen.queryByText('Monday 9:00am')).not.toBeInTheDocument()
      expect(shownList()).toEqual(['# Upcoming', 'Plant basil'])
    })
  })
})

describe('undo after delete', () => {
  const stored = () => [
    { id: 'a', ...plain('Plant basil') },
    { id: 'b', ...plain('Thin the carrots'), due: '2026-12-29', reminder: true },
    { id: 'c', ...plain('Stake the tomatoes') },
  ]

  test('the message region is always there, and empty until a delete', () => {
    storeTasks(stored())
    render(<App />)

    expect(toastRegion()).toBeEmptyDOMElement()
    expect(toastRegion()).toHaveAttribute('aria-live', 'polite')
  })

  test('a delete is announced with an Undo button', () => {
    storeTasks(stored())
    render(<App />)

    fireEvent.click(deleteButton('Thin the carrots'))

    expect(toastRegion()).toHaveTextContent('Deleted \u201cThin the carrots\u201d.')
    expect(undoButton().tagName).toBe('BUTTON')
    expect(undoButton()).toHaveAttribute('type', 'button')
    expect(toastRegion()).toContainElement(undoButton())
  })

  test('the focus moves to the message, so one Tab reaches Undo and Enter alone does nothing', () => {
    storeTasks(stored())
    render(<App />)

    fireEvent.click(deleteButton('Thin the carrots'))

    const message = toastRegion().querySelector('.toast')
    expect(message).toHaveFocus()
    expect(message).toHaveAttribute('tabindex', '-1')
    expect(undoButton()).not.toHaveAttribute('tabindex')
    // Undo is the first thing after the focused message.
    expect(message.querySelector('button')).toBe(undoButton())
  })

  test('the message does not scroll the page: it is fixed to the window', () => {
    storeTasks(stored())
    render(<App />)
    const focus = vi.spyOn(HTMLElement.prototype, 'focus')

    fireEvent.click(deleteButton('Thin the carrots'))

    expect(focus).toHaveBeenCalledTimes(1)
    expect(focus).toHaveBeenCalledWith({ preventScroll: true })
    expect(focus.mock.contexts[0]).toBe(toastRegion().querySelector('.toast'))
    expect(readFileSync('src/index.css', 'utf8')).toMatch(
      /\.toast \{[^}]*position: fixed/
    )
  })

  test('Undo puts the task back in its place, as it was', () => {
    storeTasks(stored())
    const view = render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))

    expect(storedTasks().map((task) => task.id)).toEqual(['a', 'c'])

    fireEvent.click(undoButton())

    expect(storedTasks()).toEqual(stored())
    expect(taskRow('Thin the carrots')).toHaveClass('reminder')
    expect(screen.queryByRole('button', { name: 'Undo' })).not.toBeInTheDocument()
    expect(toastRegion()).toHaveTextContent('Restored \u201cThin the carrots\u201d.')

    remount(view)

    expect(screen.getByText('Thin the carrots')).toBeInTheDocument()
    expect(storedTasks()).toEqual(stored())
  })

  test('after Undo the focus is on the task that came back', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))

    fireEvent.click(undoButton())

    expect(doneBox('Thin the carrots')).toHaveFocus()
  })

  test('Undo brings back the first and the last task in their places too', () => {
    storeTasks(stored())
    render(<App />)

    fireEvent.click(deleteButton('Plant basil'))
    fireEvent.click(undoButton())
    fireEvent.click(deleteButton('Stake the tomatoes'))
    fireEvent.click(undoButton())

    expect(storedTasks()).toEqual(stored())
  })

  test('the message goes away by itself, and the delete stands', () => {
    storeTasks(stored())
    const view = render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))

    wait(TOAST_MS - 1)
    expect(undoButton()).toBeInTheDocument()

    wait(1)
    expect(toastRegion()).toBeEmptyDOMElement()

    remount(view)

    expect(screen.queryByText('Thin the carrots')).not.toBeInTheDocument()
    expect(toastRegion()).toBeEmptyDOMElement()
  })

  test('the Restored message goes away by itself too', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))
    fireEvent.click(undoButton())

    wait(TOAST_MS)

    expect(toastRegion()).toBeEmptyDOMElement()
    expect(screen.getByText('Thin the carrots')).toBeInTheDocument()
  })

  test('a deleted task is gone after a reload even while the message is showing', () => {
    storeTasks(stored())
    const view = render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))

    remount(view)

    expect(screen.queryByText('Thin the carrots')).not.toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Undo' })).not.toBeInTheDocument()
  })

  describe('a second delete while the message is showing', () => {
    test('replaces the message: Undo brings back the second task only', () => {
      storeTasks(stored())
      render(<App />)

      fireEvent.click(deleteButton('Plant basil'))
      fireEvent.click(deleteButton('Thin the carrots'))

      expect(toastRegion()).toHaveTextContent('Deleted \u201cThin the carrots\u201d.')
      expect(toastRegion()).not.toHaveTextContent('Plant basil')
      expect(screen.getAllByRole('button', { name: 'Undo' })).toHaveLength(1)

      fireEvent.click(undoButton())

      expect(storedTasks().map((task) => task.id)).toEqual(['b', 'c'])
      expect(screen.queryByText('Plant basil')).not.toBeInTheDocument()
      expect(screen.queryByRole('button', { name: 'Undo' })).not.toBeInTheDocument()
    })

    test('starts the clock again', () => {
      storeTasks(stored())
      render(<App />)

      fireEvent.click(deleteButton('Plant basil'))
      wait(TOAST_MS - 1000)
      fireEvent.click(deleteButton('Thin the carrots'))
      wait(TOAST_MS - 1000)

      expect(undoButton()).toBeInTheDocument()
      expect(toastRegion().querySelector('.toast')).toHaveFocus()

      wait(1000)

      expect(toastRegion()).toBeEmptyDOMElement()
    })
  })

  test('the clock stops while the focus is on Undo, and starts again after', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))

    act(() => undoButton().focus())
    wait(TOAST_MS * 3)

    expect(undoButton()).toBeInTheDocument()

    act(() => undoButton().blur())
    wait(TOAST_MS - 1)
    expect(undoButton()).toBeInTheDocument()

    wait(1)
    expect(toastRegion()).toBeEmptyDOMElement()
  })

  test('the clock stops while the pointer is over the message', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))
    const message = toastRegion().querySelector('.toast')

    fireEvent.mouseEnter(message)
    wait(TOAST_MS * 3)

    expect(undoButton()).toBeInTheDocument()

    fireEvent.mouseLeave(message)
    wait(TOAST_MS)

    expect(toastRegion()).toBeEmptyDOMElement()
  })

  test('other changes while the message shows do not restart or lose it', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Thin the carrots'))

    wait(TOAST_MS - 1000)
    fireEvent.click(reminderButton('Plant basil'))
    fireEvent.click(undoButton())

    expect(storedTasks().map((task) => task.id)).toEqual(['a', 'b', 'c'])
    expect(storedTasks()[0].reminder).toBe(true)
  })

  test('Undo keeps what another tab changed in the meantime', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Stake the tomatoes'))

    storeTasks([{ id: 'z', ...plain('Sow the peas') }])
    act(() => {
      window.dispatchEvent(new StorageEvent('storage', { key: STORAGE_KEY }))
    })
    fireEvent.click(undoButton())

    expect(storedTasks().map((task) => task.id)).toEqual(['z', 'c'])
  })

  test('Undo does not make a second copy of a task another tab already has', () => {
    storeTasks(stored())
    render(<App />)
    fireEvent.click(deleteButton('Stake the tomatoes'))

    storeTasks(stored())
    act(() => {
      window.dispatchEvent(new StorageEvent('storage', { key: STORAGE_KEY }))
    })
    fireEvent.click(undoButton())

    expect(storedTasks()).toEqual(stored())
    expect(toastRegion()).toBeEmptyDOMElement()
  })
})

describe('when saving fails', () => {
  const notice = () => screen.queryByText(/could not be saved/)

  test('there is no notice while saving works', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)

    fireEvent.click(reminderButton('Plant basil'))

    expect(notice()).not.toBeInTheDocument()
  })

  test('a notice says so, and the change still shows', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError')
    })

    expect(notice()).not.toBeInTheDocument()

    fireEvent.click(reminderButton('Plant basil'))

    expect(notice()).toHaveAttribute('role', 'alert')
    expect(notice()).toHaveTextContent(
      'Your changes could not be saved in this browser. They will be gone when this page is closed or reloaded.'
    )
    expect(taskRow('Plant basil')).toHaveClass('reminder')
    expect(alert).not.toHaveBeenCalled()
  })

  test.each([
    ['adding', () => { openForm(); typeTask('Sow the peas'); save() }],
    ['editing', () => {
      fireEvent.click(editButton('Plant basil'))
      fireEvent.click(editForm('Plant basil').getByRole('button', { name: 'Save Changes' }))
    }],
    ['marking done', () => fireEvent.click(doneBox('Plant basil'))],
    ['deleting', () => fireEvent.click(deleteButton('Plant basil'))],
  ])('%s shows the notice too', (_name, change) => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError')
    })

    change()

    expect(notice()).toBeInTheDocument()
  })

  test('the notice goes away once a save works again', () => {
    storeTasks([{ id: 'a', ...plain('Plant basil') }])
    render(<App />)
    const setItem = vi
      .spyOn(Storage.prototype, 'setItem')
      .mockImplementation(() => {
        throw new Error('QuotaExceededError')
      })
    fireEvent.click(reminderButton('Plant basil'))

    setItem.mockRestore()
    fireEvent.click(reminderButton('Plant basil'))

    expect(notice()).not.toBeInTheDocument()
    expect(storedTasks()[0].reminder).toBe(false)
  })

  test('the notice shows when storage is not available at all', () => {
    vi.spyOn(window, 'localStorage', 'get').mockImplementation(() => {
      throw new Error('SecurityError')
    })
    render(<App />)

    fireEvent.click(doneBox(SAMPLE_TASKS[0].text))

    expect(notice()).toBeInTheDocument()
  })
})
