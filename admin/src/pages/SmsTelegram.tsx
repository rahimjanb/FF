import { useState, type FormEvent } from 'react'
import { api } from '../api/client'
import type { SmsMessage, SmsSettings, TelegramSettings } from '../api/types'
import { Badge, Button, ErrorBanner, Field, Modal } from '../components/ui'
import { fmtDateTime, type Tone } from '../lib/format'
import { errorMessage } from '../lib/useAsync'
import { smsError, smsStatusLabel, smsStatusTone, telegramInactiveLabel } from './smsLabels'

function statusOf(t: TelegramSettings): { label: string; tone: Tone } {
  if (t.isActive && t.source === 'Log') return { label: 'Режим разработки: коды пишутся в журнал', tone: 'blue' }
  if (t.isActive && t.lastCheck && !t.lastCheck.ok) return { label: 'Включено · проверка не прошла', tone: 'orange' }
  if (t.isActive) return { label: 'Работает · Telegram Gateway', tone: 'green' }
  return { label: telegramInactiveLabel[t.inactiveReason ?? ''] ?? 'Выключено', tone: t.inactiveReason === 'disabled' ? 'gray' : 'orange' }
}

/**
 * Settings → SMS → Telegram: one-time codes through Telegram Gateway. In the app the client chooses Telegram or SMS
 * and can switch; a code Telegram cannot take can go by SMS. The token is write-only, like the Eskiz key.
 */
export function TelegramSettingsCard({ initial, onChanged }: { initial: SmsSettings; onChanged(): void }) {
  const [current, setCurrent] = useState(initial)
  const t = current.telegram
  const [enabled, setEnabled] = useState(t?.enabled ?? false)
  const [fallback, setFallback] = useState(t?.smsFallback ?? true)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)
  const [busy, setBusy] = useState(false)
  const [checking, setChecking] = useState(false)
  const [tokenAction, setTokenAction] = useState<'set' | 'delete' | null>(null)
  const [testing, setTesting] = useState(false)

  if (!t) return <ErrorBanner message="Сервер не поддерживает коды в Telegram: обновите API." />
  const status = statusOf(t)
  const dirty = enabled !== t.enabled || fallback !== t.smsFallback
  const tokenSet = t.tokenReadable || t.configToken

  function apply(next: SmsSettings) {
    setCurrent(next)
    setEnabled(next.telegram?.enabled ?? false)
    setFallback(next.telegram?.smsFallback ?? true)
    onChanged()
  }

  async function save(e: FormEvent) {
    e.preventDefault()
    setBusy(true); setError(null); setSaved(false)
    try {
      apply(await api<SmsSettings>('/api/admin/sms/telegram', {
        method: 'PUT', body: { enabled, smsFallback: fallback, version: current.version },
      }))
      setSaved(true)
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  async function check() {
    setChecking(true); setError(null); setSaved(false)
    try { apply(await api<SmsSettings>('/api/admin/sms/telegram/check', { method: 'POST' })) }
    catch (err) { setError(errorMessage(err)) } finally { setChecking(false) }
  }

  return (
    <>
      <section className="card" aria-label="Коды в Telegram" data-testid="telegram-settings">
        <div className="card-header">
          <div>
            <h2>Коды в Telegram</h2>
            <div className="muted small">
              Коды подтверждения через Telegram Gateway: приходят в Telegram по номеру телефона, $0.01 за доставленный код,
              за недоставленные Telegram возвращает оплату. В приложении клиент выбирает Telegram или SMS и может переключиться.
              Через Telegram уходят только коды; напоминания и сообщения клуба — по SMS.
            </div>
          </div>
          <Badge tone={status.tone}>{status.label}</Badge>
        </div>

        <form className="form" onSubmit={save}>
          <ErrorBanner message={error} />
          {saved && <div className="banner banner-success">Сохранено. Изменения уже действуют.</div>}
          {!current.encryptionConfigured && (
            <ErrorBanner message="На сервере не задан ключ шифрования Integrations__EncryptionKey: токен сохранить нельзя (можно задать его переменной окружения TELEGRAM_GATEWAY_TOKEN)." />
          )}
          <label className="check">
            <input type="checkbox" checked={enabled} data-testid="tg-enabled" onChange={e => setEnabled(e.target.checked)} />
            Коды в Telegram включены
          </label>
          <label className="check">
            <input type="checkbox" checked={fallback} data-testid="tg-fallback" onChange={e => setFallback(e.target.checked)} />
            Если Telegram не принял код (у номера нет Telegram, ошибка) — сразу отправить тот же код по SMS
          </label>
          {fallback && !current.isActive && (
            <p className="muted small">SMS сейчас выключены: запасной SMS не уйдёт, пока они не включены во вкладке «Подключение».</p>
          )}

          <div className="secret-row">
            <div>
              <div className="field-label">Токен Telegram Gateway</div>
              {t.tokenSet
                ? <div><code data-testid="tg-token-mask">{t.tokenMask ?? '••••'}</code> <span className="muted small">задан {fmtDateTime(t.tokenSetAt)}</span>
                    {!t.tokenReadable && <div className="field-error">Не расшифровывается (сменён ключ шифрования сервера) — задайте заново.</div>}</div>
                : t.configToken ? <div className="muted">Задан в настройках сервера (TELEGRAM_GATEWAY_TOKEN)</div>
                : <div className="muted">Не задан</div>}
              <div className="muted small">
                gateway.telegram.org → войти по номеру Telegram → настройки аккаунта → API token. Баланс пополняется там же (через Fragment).
                Токен хранится зашифрованным и не показывается.
              </div>
            </div>
            <div className="row-actions">
              <Button type="button" variant="secondary" disabled={!current.encryptionConfigured} data-testid="tg-token-set"
                onClick={() => setTokenAction('set')}>{t.tokenSet ? 'Заменить' : 'Задать токен'}</Button>
              {t.tokenSet && <Button type="button" variant="ghost" onClick={() => setTokenAction('delete')}>Удалить</Button>}
            </div>
          </div>

          <div className="secret-row">
            <div>
              <div className="field-label">Проверка</div>
              <div className="muted small">«Проверить» спрашивает Telegram, принят ли токен, — ничего не отправляет. «Тестовый код» отправляет код
                на номер: бесплатно на номер владельца аккаунта Gateway, на другие — как обычный код.</div>
            </div>
            <div className="row-actions">
              <Button type="button" variant="secondary" data-testid="tg-check" disabled={checking || !tokenSet} onClick={check}>
                {checking ? 'Проверяем…' : 'Проверить'}
              </Button>
              <Button type="button" variant="secondary" data-testid="tg-test-open" disabled={!tokenSet} onClick={() => setTesting(true)}>
                Тестовый код
              </Button>
            </div>
          </div>
          {t.lastCheck && (
            <div className={`banner ${t.lastCheck.ok ? 'banner-success' : 'banner-error'}`} data-testid="tg-check-result" style={{ display: 'block' }}>
              <b>{t.lastCheck.ok ? 'Токен работает' : 'Токен не работает'}</b> · {fmtDateTime(t.lastCheck.at)}
              <div className="small" style={{ marginTop: 4, wordBreak: 'break-word' }}>{t.lastCheck.message}</div>
            </div>
          )}

          <div className="kv" style={{ margin: '8px 0' }}>
            <div><span>Баланс Telegram Gateway</span><b>{t.balance === null ? 'появится после первого платного кода' : `$${t.balance.toFixed(2)}`}
              {t.balance !== null && t.balanceAt && <span className="muted small"> · {fmtDateTime(t.balanceAt)}</span>}</b></div>
            <div><span>За месяц</span><b data-testid="tg-month">кодов {t.month.total}, принято {t.month.accepted}, доставлено {t.month.delivered}, не доставлено {t.month.failed}</b></div>
            {t.lastError && (
              <div><span>Последняя ошибка</span><b className="field-error" style={{ wordBreak: 'break-word', textAlign: 'right' }}>{t.lastError}
                <span className="muted small"> · {fmtDateTime(t.lastErrorAt)}</span></b></div>
            )}
          </div>

          <p className="muted small">
            Когда и где нужен код (регистрация, вход по коду, «Забыли пароль?», подтверждение номера), задаётся во вкладке «Подключение» —
            одинаково для SMS и Telegram. Telegram работает и без SMS: тогда в приложении предлагается только он.
          </p>
          <div className="form-actions">
            <Button type="submit" disabled={busy || !dirty} data-testid="tg-save">Сохранить</Button>
          </div>
        </form>
      </section>

      {tokenAction && (
        <TokenModal kind={tokenAction} onClose={() => setTokenAction(null)} onDone={next => { setTokenAction(null); apply(next) }} />
      )}
      {testing && <TestCodeModal onClose={() => setTesting(false)} />}
    </>
  )
}

function TokenModal({ kind, onClose, onDone }: { kind: 'set' | 'delete'; onClose(): void; onDone(next: SmsSettings): void }) {
  const [value, setValue] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  async function submit(e: FormEvent) {
    e.preventDefault()
    setBusy(true); setError(null)
    try {
      onDone(await api<SmsSettings>('/api/admin/sms/telegram/token', kind === 'set' ? { method: 'PUT', body: { value } } : { method: 'DELETE' }))
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  return (
    <Modal title={kind === 'set' ? 'Токен Telegram Gateway' : 'Удалить токен Telegram?'} onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        {kind === 'set' ? (
          <Field label="Токен" hint="Из настроек аккаунта gateway.telegram.org. Сохраняется зашифрованным, видны только последние 4 символа.">
            <input type="password" value={value} onChange={e => setValue(e.target.value)} required minLength={16} maxLength={512}
              autoComplete="off" autoFocus spellCheck={false} data-testid="tg-token-input" />
          </Field>
        ) : <p>Токен будет удалён. Коды в Telegram перестанут уходить, пока токен не задан снова (или задан в настройках сервера).</p>}
        <div className="form-actions">
          <Button type="button" variant="secondary" onClick={onClose}>Отмена</Button>
          <Button type="submit" variant={kind === 'set' ? 'primary' : 'danger'} disabled={busy} data-testid="tg-token-save">
            {kind === 'set' ? 'Сохранить токен' : 'Удалить'}
          </Button>
        </div>
      </form>
    </Modal>
  )
}

function TestCodeModal({ onClose }: { onClose(): void }) {
  const [phone, setPhone] = useState('+998')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<SmsMessage | null>(null)

  async function submit(e: FormEvent) {
    e.preventDefault()
    if (!window.confirm('Отправить тестовый код в Telegram? На номер владельца аккаунта Gateway — бесплатно, на другие — $0.01.')) return
    setBusy(true); setError(null); setResult(null)
    try { setResult(await api<SmsMessage>('/api/admin/sms/telegram/test', { method: 'POST', body: { phone } })) }
    catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  return (
    <Modal title="Тестовый код в Telegram" onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        <Field label="Номер телефона" hint="Номер, к которому привязан Telegram. Придёт случайный код — вводить его никуда не нужно.">
          <input value={phone} onChange={e => setPhone(e.target.value)} required data-testid="tg-test-phone" />
        </Field>
        {result && (
          <div className={`banner ${result.status === 'Failed' ? 'banner-error' : 'banner-success'}`} data-testid="tg-test-result" style={{ display: 'block' }}>
            <Badge tone={smsStatusTone[result.status]}>{smsStatusLabel[result.status]}</Badge> {result.text}
            {smsError(result.errorCode, result.error, 'Telegram') && <div className="small">{smsError(result.errorCode, result.error, 'Telegram')}</div>}
            {result.status === 'Sent' && <div className="muted small">Статус доставки появится в «Истории».</div>}
          </div>
        )}
        <div className="form-actions">
          <Button type="button" variant="secondary" onClick={onClose}>Закрыть</Button>
          <Button type="submit" disabled={busy} data-testid="tg-test-send">{busy ? 'Отправляем…' : 'Отправить'}</Button>
        </div>
      </form>
    </Modal>
  )
}
