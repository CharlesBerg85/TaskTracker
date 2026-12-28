import { useId, useRef, useState } from 'react'
import { QUICK_PICKS, addDays, buildDue, splitDue } from '../dueDate'
import { useToday } from '../useToday'

const NEW_TASK = { text: '', due: '', reminder: false }

// The form for a task's text, due date and reminder. AddTask uses it empty,
// and a task row uses it to edit the task it is given. With `onCancel` it
// gets a Cancel button and Escape cancels too.
const TaskForm = ({
  task = NEW_TASK,
  label,
  className = 'add-form',
  submitLabel = 'Save Task',
  resetOnSave = false,
  onSave,
  onCancel,
}) => {
  const [text, setText] = useState(task.text)
  const [date, setDate] = useState(() => splitDue(task.due).date)
  const [time, setTime] = useState(() => splitDue(task.due).time)
  const [reminder, setReminder] = useState(task.reminder === true)
  const [error, setError] = useState('')
  const textInput = useRef(null)
  const today = useToday()
  // Two forms can be open at once (adding and editing), so ids are per form.
  const id = useId()

  const onSubmit = (e) => {
    e.preventDefault()

    const trimmed = text.trim()
    if (!trimmed) {
      setError('Please add a task')
      textInput.current?.focus()
      return
    }

    // A time whose date was cleared afterwards still means today.
    onSave({
      text: trimmed,
      due: buildDue(date || (time ? today : ''), time),
      reminder,
    })

    if (resetOnSave) {
      setText('')
      setDate('')
      setTime('')
      setReminder(false)
      setError('')
    }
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

  const onKeyDown = (e) => {
    if (e.key === 'Escape' && onCancel) {
      e.stopPropagation()
      onCancel()
    }
  }

  return (
    <form
      className={className}
      aria-label={label}
      onSubmit={onSubmit}
      onKeyDown={onKeyDown}
      noValidate
    >
      <div className='form-control'>
        <label htmlFor={`${id}-text`}>Task</label>
        <input
          id={`${id}-text`}
          ref={textInput}
          type='text'
          placeholder='Add Task'
          value={text}
          onChange={onTextChange}
          aria-invalid={error ? 'true' : undefined}
          aria-describedby={error ? `${id}-text-error` : undefined}
          autoFocus
        />
        {error && (
          <p id={`${id}-text-error`} className='form-error' role='alert'>
            {error}
          </p>
        )}
      </div>
      <fieldset className='form-control due'>
        <legend>Due</legend>
        <div className='due-fields'>
          <div>
            <label htmlFor={`${id}-date`}>Date</label>
            <input
              id={`${id}-date`}
              type='date'
              // Without a max, browsers accept a five-digit year, which is
              // not a due date this app can store.
              max='9999-12-31'
              value={date}
              onChange={(e) => setDate(e.target.value)}
            />
          </div>
          <div>
            <label htmlFor={`${id}-time`}>Time (optional)</label>
            <input
              id={`${id}-time`}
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
        <label htmlFor={`${id}-reminder`}>Set Reminder</label>
        <input
          id={`${id}-reminder`}
          type='checkbox'
          checked={reminder}
          onChange={(e) => setReminder(e.currentTarget.checked)}
        />
      </div>

      <input type='submit' value={submitLabel} className='btn btn-block' />
      {onCancel && (
        <button type='button' className='btn btn-block btn-quiet' onClick={onCancel}>
          Cancel
        </button>
      )}
    </form>
  )
}

export default TaskForm
