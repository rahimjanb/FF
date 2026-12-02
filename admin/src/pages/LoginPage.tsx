import { useState, type FormEvent } from 'react'
import { Navigate, useLocation, type Location } from 'react-router'
import { useAuth } from '../auth/AuthContext'
import { Button, ErrorBanner, Field } from '../components/ui'
import { errorMessage, fieldErrors } from '../lib/useAsync'

export function LoginPage() {
  const { user, login } = useAuth()
  const from = (useLocation().state as { from?: Location } | null)?.from
  const [phone, setPhone] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [phoneError, setPhoneError] = useState<string | undefined>()
  const [busy, setBusy] = useState(false)

  // After signing in, return to the page that was asked for (deep link, or where the session ended).
  if (user) return <Navigate to={from ? `${from.pathname}${from.search}${from.hash}` : '/'} replace />

  async function submit(e: FormEvent) {
    e.preventDefault()
    setBusy(true)
    setError(null)
    setPhoneError(undefined)
    try { await login(phone, password) } catch (err) {
      const fields = fieldErrors(err)
      // A malformed number is a typo in the form, not wrong credentials: say so under the field.
      if (fields.phone) setPhoneError(fields.phone)
      else setError(errorMessage(err))
    } finally { setBusy(false) }
  }

  return (
    <div className="login">
      <form className="login-card" onSubmit={submit}>
        <div className="brand brand-lg">Fitness <b>Formulasi</b></div>
        <p className="muted">Вход для администраторов клуба</p>
        <ErrorBanner message={error} />
        <Field label="Номер телефона" error={phoneError}>
          <input value={phone} onChange={e => setPhone(e.target.value)} placeholder="+998 90 123 45 67" autoComplete="username" required />
        </Field>
        <Field label="Пароль">
          <input type="password" value={password} onChange={e => setPassword(e.target.value)} autoComplete="current-password" required />
        </Field>
        <Button type="submit" disabled={busy}>{busy ? 'Вход…' : 'Войти'}</Button>
      </form>
    </div>
  )
}
