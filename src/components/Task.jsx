import { FaBell, FaPen, FaRegBell, FaTimes } from 'react-icons/fa'
import { formatDue } from '../dueDate'
import TaskForm from './TaskForm'

const Task = ({
  task,
  today,
  editing = false,
  onDelete,
  onToggle,
  onToggleDone,
  onEdit,
  onSave,
  onCancelEdit,
}) => {
  // Tasks saved before due dates have free text in `day` instead.
  const due = task.due ? formatDue(task.due, today) : ''

  // Double-click still toggles the reminder, but not when it lands on one of
  // the controls: their own clicks have already handled it.
  const onDoubleClick = (e) => {
    if (!e.target.closest('button, input')) onToggle(task.id)
  }

  if (editing) {
    return (
      <div className='task editing' data-task-id={task.id}>
        <TaskForm
          task={task}
          label={`Edit ${task.text}`}
          className='edit-form'
          submitLabel='Save Changes'
          onSave={(changes) => onSave(task.id, changes)}
          onCancel={() => onCancelEdit(task.id)}
        />
      </div>
    )
  }

  const className = ['task', task.reminder && 'reminder', task.done && 'done']
    .filter(Boolean)
    .join(' ')

  return (
    <div
      className={className}
      data-task-id={task.id}
      onDoubleClick={onDoubleClick}
    >
      <div className='task-head'>
        <input
          type='checkbox'
          className='task-done'
          aria-label={`Mark ${task.text} done`}
          title={task.done ? 'Mark as not done' : 'Mark as done'}
          checked={task.done === true}
          onChange={() => onToggleDone(task.id)}
        />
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
            data-edit
            aria-label={`Edit ${task.text}`}
            title='Edit task'
            onClick={() => onEdit(task.id)}
          >
            <FaPen aria-hidden='true' style={{ fontSize: 15 }} />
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
