import { readFileSync } from 'node:fs'
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest'
import App from './App'
import { version } from '../package.json'
import { STORAGE_KEY, createSampleTasks } from './storage'

const storeTasks = (tasks) =>
  localStorage.setItem(STORAGE_KEY, JSON.stringify(tasks))

const storedTasks = () => JSON.parse(localStorage.getItem(STORAGE_KEY))

const taskRow = (text) => screen.getByText(text).closest('.task')

const deleteButton = (text) =>
  screen.getByRole('button', { name: `Delete ${text}` })

const reminderButton = (text) =>
  screen.getByRole('button', { name: `Reminder for ${text}` })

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

const plain = (text) => ({ text, day: '', due: '', reminder: false })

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
