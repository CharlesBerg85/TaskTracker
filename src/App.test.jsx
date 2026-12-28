import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import App from './App'
import { SAMPLE_TASKS, STORAGE_KEY } from './storage'

const storeTasks = (tasks) =>
  localStorage.setItem(STORAGE_KEY, JSON.stringify(tasks))

const taskRow = (text) => screen.getByText(text).closest('.task')

// Unmount and mount again: the nearest thing to a page reload in jsdom.
const remount = (view) => {
  view.unmount()
  return render(<App />)
}

beforeEach(() => {
  localStorage.clear()
  vi.stubGlobal('fetch', vi.fn())
})

afterEach(() => {
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

test('first visit shows the header and the sample tasks, with no network call', () => {
  render(<App />)

  expect(
    screen.getByRole('heading', { name: 'Task Tracker' })
  ).toBeInTheDocument()
  expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
  for (const task of SAMPLE_TASKS) {
    expect(screen.getByText(task.text)).toBeInTheDocument()
  }
  expect(fetch).not.toHaveBeenCalled()
})

test('shows the stored tasks instead of the samples', () => {
  storeTasks([{ id: 'a', text: 'Plant basil', day: 'Monday', reminder: false }])

  render(<App />)

  expect(screen.getByText('Plant basil')).toBeInTheDocument()
  expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
})

test('an added task is still there after a remount', () => {
  storeTasks([])
  const view = render(<App />)

  fireEvent.click(screen.getByRole('button', { name: 'Add' }))
  fireEvent.change(screen.getByPlaceholderText('Add Task'), {
    target: { value: 'Plant basil' },
  })
  fireEvent.change(screen.getByPlaceholderText('Add Day & Time'), {
    target: { value: 'Monday 9:00am' },
  })
  fireEvent.click(screen.getByRole('checkbox'))
  fireEvent.click(screen.getByRole('button', { name: 'Save Task' }))

  expect(screen.getByText('Plant basil')).toBeInTheDocument()

  remount(view)

  expect(screen.getByText('Plant basil')).toBeInTheDocument()
  expect(screen.getByText('Monday 9:00am')).toBeInTheDocument()
  expect(taskRow('Plant basil')).toHaveClass('reminder')
})

test('added tasks get ids of their own', () => {
  storeTasks([])
  render(<App />)

  fireEvent.click(screen.getByRole('button', { name: 'Add' }))
  for (const text of ['First', 'Second']) {
    fireEvent.change(screen.getByPlaceholderText('Add Task'), {
      target: { value: text },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Save Task' }))
  }

  const [first, second] = JSON.parse(localStorage.getItem(STORAGE_KEY))
  expect(first.id).toBeTruthy()
  expect(second.id).toBeTruthy()
  expect(first.id).not.toBe(second.id)
})

test('a deleted task stays deleted after a remount', () => {
  storeTasks([
    { id: 'a', text: 'Plant basil', day: '', reminder: false },
    { id: 'b', text: 'Thin the carrots', day: '', reminder: false },
  ])
  const view = render(<App />)

  fireEvent.click(taskRow('Plant basil').querySelector('svg'))

  expect(screen.queryByText('Plant basil')).not.toBeInTheDocument()

  remount(view)

  expect(screen.queryByText('Plant basil')).not.toBeInTheDocument()
  expect(screen.getByText('Thin the carrots')).toBeInTheDocument()
})

test('deleting the last task leaves an empty list, not the samples, after a remount', () => {
  storeTasks([{ id: 'a', text: 'Plant basil', day: '', reminder: false }])
  const view = render(<App />)

  fireEvent.click(taskRow('Plant basil').querySelector('svg'))
  remount(view)

  expect(screen.getByText('No Tasks To Show')).toBeInTheDocument()
  expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
})

test('a toggled reminder is kept after a remount', () => {
  storeTasks([
    { id: 'a', text: 'Plant basil', day: '', reminder: false },
    { id: 'b', text: 'Thin the carrots', day: '', reminder: false },
  ])
  let view = render(<App />)

  fireEvent.doubleClick(taskRow('Plant basil'))

  expect(taskRow('Plant basil')).toHaveClass('reminder')

  view = remount(view)

  expect(taskRow('Plant basil')).toHaveClass('reminder')
  expect(taskRow('Thin the carrots')).not.toHaveClass('reminder')

  fireEvent.doubleClick(taskRow('Plant basil'))
  view = remount(view)

  expect(taskRow('Plant basil')).not.toHaveClass('reminder')
})

test('a task added in another tab shows up and survives the next change here', () => {
  storeTasks([{ id: 'a', text: 'Plant basil', day: '', reminder: false }])
  render(<App />)

  // What the browser does in this tab when another tab saves.
  storeTasks([
    { id: 'a', text: 'Plant basil', day: '', reminder: false },
    { id: 'b', text: 'Thin the carrots', day: '', reminder: false },
  ])
  act(() => {
    window.dispatchEvent(new StorageEvent('storage', { key: STORAGE_KEY }))
  })

  expect(screen.getByText('Thin the carrots')).toBeInTheDocument()

  fireEvent.click(taskRow('Plant basil').querySelector('svg'))

  expect(JSON.parse(localStorage.getItem(STORAGE_KEY))).toEqual([
    { id: 'b', text: 'Thin the carrots', day: '', reminder: false },
  ])
})

test('corrupted storage does not crash the app', () => {
  localStorage.setItem(STORAGE_KEY, '{not json')

  render(<App />)

  expect(screen.getByText('No Tasks To Show')).toBeInTheDocument()
})

test('the app still works when storage is unavailable', () => {
  vi.spyOn(window, 'localStorage', 'get').mockImplementation(() => {
    throw new Error('SecurityError')
  })

  render(<App />)
  fireEvent.click(taskRow(SAMPLE_TASKS[0].text).querySelector('svg'))

  expect(screen.queryByText(SAMPLE_TASKS[0].text)).not.toBeInTheDocument()
  expect(screen.getByText(SAMPLE_TASKS[1].text)).toBeInTheDocument()
})
