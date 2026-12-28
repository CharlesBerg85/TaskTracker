import { Link, useLocation } from 'react-router-dom'

const Footer = () => {
  const onAbout = useLocation().pathname === '/about'

  return (
    <footer>
      <p>Copyright &copy; {new Date().getFullYear()}</p>
      {onAbout ? <Link to='/'>Back to tasks</Link> : <Link to='/about'>About</Link>}
    </footer>
  )
}

export default Footer
