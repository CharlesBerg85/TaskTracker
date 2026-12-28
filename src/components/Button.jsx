const Button = ({ color = 'steelblue', text, onClick, ...rest }) => {
  return (
    <button
      type='button'
      onClick={onClick}
      style={{ backgroundColor: color }}
      className='btn'
      {...rest}
    >
      {text}
    </button>
  )
}

export default Button
