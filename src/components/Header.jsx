import { useLocation } from 'react-router-dom'
import Button from './Button'

const Header = ({ title = 'Task Tracker', onAdd, showAdd }) => {
  // The Add form only exists on the task list, so the button does too.
  const onTaskList = useLocation().pathname === '/'

  return (
    <header className='header'>
      <h1>{title}</h1>
      {onTaskList && (
        <Button
          color={showAdd ? 'red' : 'green'}
          text={showAdd ? 'Close' : 'Add'}
          onClick={onAdd}
          aria-expanded={showAdd}
        />
      )}
    </header>
  )
}

export default Header
