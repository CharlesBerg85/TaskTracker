import { FaBell, FaRegBell, FaTimes } from 'react-icons/fa'
import { formatDue } from '../dueDate'

const Task = ({ task, today, onDelete, onToggle }) => {
  // Tasks saved before due dates have free text in `day` instead.
  const due = task.due ? formatDue(task.due, today) : ''

  // Double-click still toggles the reminder, but not when it lands on one of
  // the buttons: their own clicks have already handled it.
  const onDoubleClick = (e) => {
    if (!e.target.closest('button')) onToggle(task.id)
  }

  return (
    <div
      className={`task${task.reminder ? ' reminder' : ''}`}
      onDoubleClick={onDoubleClick}
    >
      <div className='task-head'>
        <h3>{task.text}</h3>
        <div className='task-actions'>
          <button
            type='button'
            className='icon-btn'
            aria-label={`Reminder for ${task.text}`}
            aria-pressed={task.reminder === true}
            title={task.reminder ? 'Turn reminder off' : 'Turn reminder on'}
            onClick={() => onToggle(task.id)}
          >
            {task.reminder ? (
              <FaBell aria-hidden='true' style={{ color: 'green' }} />
            ) : (
              <FaRegBell aria-hidden='true' />
            )}
          </button>
          <button
            type='button'
            className='icon-btn'
            aria-label={`Delete ${task.text}`}
            title='Delete task'
            onClick={() => onDelete(task.id)}
          >
            <FaTimes aria-hidden='true' style={{ color: 'red' }} />
          </button>
        </div>
      </div>
      {due ? (
        <p>
          <time dateTime={task.due}>{due}</time>
        </p>
      ) : (
        task.day && <p>{task.day}</p>
      )}
    </div>
  )
}

export default Task
