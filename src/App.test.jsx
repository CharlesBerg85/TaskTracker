import { render, screen } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import App from './App'

beforeEach(() => {
  vi.stubGlobal(
    'fetch',
    vi.fn(async () => ({
      status: 200,
      json: async () => [
        { id: 1, text: 'Water the lettuce', day: 'Today', reminder: true },
      ],
    }))
  )
})

afterEach(() => {
  vi.unstubAllGlobals()
})

test('renders the header and the tasks it fetched', async () => {
  render(<App />)

  expect(
    screen.getByRole('heading', { name: 'Task Tracker' })
  ).toBeInTheDocument()
  expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
  expect(await screen.findByText('Water the lettuce')).toBeInTheDocument()
  expect(fetch).toHaveBeenCalledWith('http://localhost:5000/tasks')
})
