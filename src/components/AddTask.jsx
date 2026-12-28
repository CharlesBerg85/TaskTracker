import { useRef, useState } from 'react'
import { QUICK_PICKS, addDays, buildDue } from '../dueDate'
import { useToday } from '../useToday'

const AddTask = ({ onAdd }) => {
  const [text, setText] = useState('')
  const [date, setDate] = useState('')
  const [time, setTime] = useState('')
  const [reminder, setReminder] = useState(false)
  const [error, setError] = useState('')
  const textInput = useRef(null)
  const today = useToday()

  const onSubmit = (e) => {
    e.preventDefault()

    const trimmed = text.trim()
    if (!trimmed) {
      setError('Please add a task')
      textInput.current?.focus()
      return
    }

    // A time whose date was cleared afterwards still means today.
    onAdd({
      text: trimmed,
      due: buildDue(date || (time ? today : ''), time),
      reminder,
    })

    setText('')
    setDate('')
    setTime('')
    setReminder(false)
    setError('')
  }

  const onTextChange = (e) => {
    setText(e.target.value)
    if (e.target.value.trim()) setError('')
  }

  // A time needs a day to belong to: a time alone means today.
  const onTimeChange = (e) => {
    setTime(e.target.value)
    if (e.target.value && !date) setDate(today)
  }

  const clearDue = () => {
    setDate('')
    setTime('')
  }

  return (
    <form className='add-form' onSubmit={onSubmit} noValidate>
      <div className='form-control'>
        <label htmlFor='task-text'>Task</label>
        <input
          id='task-text'
          ref={textInput}
          type='text'
          placeholder='Add Task'
          value={text}
          onChange={onTextChange}
          aria-invalid={error ? 'true' : undefined}
          aria-describedby={error ? 'task-text-error' : undefined}
          autoFocus
        />
        {error && (
          <p id='task-text-error' className='form-error' role='alert'>
            {error}
          </p>
        )}
      </div>
      <fieldset className='form-control due'>
        <legend>Due</legend>
        <div className='due-fields'>
          <div>
            <label htmlFor='task-date'>Date</label>
            <input
              id='task-date'
              type='date'
              value={date}
              onChange={(e) => setDate(e.target.value)}
            />
          </div>
          <div>
            <label htmlFor='task-time'>Time (optional)</label>
            <input
              id='task-time'
              type='time'
              value={time}
              onChange={onTimeChange}
            />
          </div>
        </div>
        <div className='quick-picks'>
          {QUICK_PICKS.map((pick) => {
            const pickDate = addDays(today, pick.days)
            return (
              <button
                key={pick.label}
                type='button'
                className='chip'
                aria-pressed={date === pickDate}
                onClick={() => setDate(pickDate)}
              >
                {pick.label}
              </button>
            )
          })}
          <button
            type='button'
            className='chip'
            aria-pressed={date === ''}
            onClick={clearDue}
          >
            No date
          </button>
        </div>
      </fieldset>
      <div className='form-control form-control-check'>
        <label htmlFor='task-reminder'>Set Reminder</label>
        <input
          id='task-reminder'
          type='checkbox'
          checked={reminder}
          onChange={(e) => setReminder(e.currentTarget.checked)}
        />
      </div>

      <input type='submit' value='Save Task' className='btn btn-block' />
    </form>
  )
}

export default AddTask
