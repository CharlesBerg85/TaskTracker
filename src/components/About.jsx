import { version } from '../../package.json'

const About = () => {
  return (
    <div className='about'>
      <h2>About</h2>
      <p>
        Task Tracker is a small list for the things you need to do and when
        they are due.
      </p>
      <ul>
        <li>Use Add to write a task and pick a due date.</li>
        <li>Use the bell on a task to turn its reminder on or off.</li>
        <li>Tick a task when it is done. Done tasks move to the Done view.</li>
        <li>Use the pencil on a task to change it.</li>
        <li>
          Use the cross on a task to delete it. Undo brings it back for a few
          seconds.
        </li>
      </ul>
      <p>
        Your tasks are kept in this browser only. Nothing is sent anywhere.
      </p>
      <p>Version {version}</p>
    </div>
  )
}

export default About
