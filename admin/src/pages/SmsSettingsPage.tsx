import { useState, type FormEvent } from 'react'
import { api } from '../api/client'
import type { AuditEntry, SmsCategory, SmsEvent, SmsMessage, SmsSettings } from '../api/types'
import { useAuth } from '../auth/AuthContext'
import { Badge, Button, DataState, ErrorBanner, Field, Modal } from '../components/ui'
import { fmtDateTime, fmtMoney, type Tone } from '../lib/format'
import { errorMessage, useAsync } from '../lib/useAsync'
import { SmsBroadcast, SmsHistory, SmsTemplates } from './SmsParts'
import { TelegramSettingsCard } from './SmsTelegram'
import { smsCategoryLabel, smsError, smsEventLabel, smsInactiveLabel, smsStatusLabel, smsStatusTone } from './smsLabels'

type Tab = 'connection' | 'telegram' | 'notices' | 'templates' | 'history' | 'broadcast'

/**
 * Settings → SMS: the Eskiz gateway and codes in Telegram (Telegram Gateway). Settings, templates and the mailing need
 * the integrations permission; the history is open to every administrator.
 */
export function SmsSettingsPage() {
  const { user } = useAuth()
  const allowed = !!user?.canManageIntegrations
  const [tab, setTab] = useState<Tab>(allowed ? 'connection' : 'history')
  const settings = useAsync(() => (allowed ? api<SmsSettings>('/api/admin/sms') : Promise.resolve(null)), [allowed])

  const tabs: [Tab, string][] = allowed
    ? [['connection', 'Подключение'], ['telegram', 'Telegram'], ['notices', 'Уведомления'], ['templates', 'Шаблоны'], ['history', 'История'],
      ['broadcast', 'Рассылка']]
    : [['history', 'История']]

  return (
    <div data-testid="sms-settings">
      <div className="tabs sub-tabs" role="tablist">
        {tabs.map(([id, label]) => (
          <button key={id} type="button" role="tab" aria-selected={tab === id} className={`tab ${tab === id ? 'active' : ''}`}
            onClick={() => setTab(id)}>{label}</button>
        ))}
      </div>
      {settings.data?.testCodeEnabled && (
        <div className="banner banner-warning" data-testid="sms-test-code-on">
          Включён универсальный тестовый код (Sms__Otp__TestCode): вместо любого запрошенного кода подходит он. Работает только на
          сервере в режиме разработки. Отключите, когда тесты закончатся.
        </div>
      )}
      {!allowed && (
        <p className="muted small">Настройки SMS доступны администраторам с правом управления интеграциями; здесь — история отправленных SMS.</p>
      )}
      {tab === 'history' && <SmsHistory />}
      {allowed && tab !== 'history' && (
        <DataState loading={settings.loading && !settings.data} error={settings.error} empty={false} onRetry={settings.reload}>
          {settings.data && (
            tab === 'templates' ? <SmsTemplates />
              : tab === 'broadcast' ? <SmsBroadcast settings={settings.data} />
              : tab === 'telegram' ? <TelegramSettingsCard initial={settings.data} onChanged={settings.reload} />
              : <SmsSettingsForm key={tab} initial={settings.data} tab={tab} onChanged={settings.reload} />
          )}
        </DataState>
      )}
    </div>
  )
}

interface Form {
  isEnabled: boolean; email: string; senderId: string; registrationRequiresCode: boolean; loginByCodeEnabled: boolean
  passwordResetEnabled: boolean; loginRequiresConfirmedPhone: boolean; disabledEvents: SmsEvent[]; expiringSoonDays: string; reminderHour: string; quietHoursStart: string
  quietHoursEnd: string; dailyLimit: string; perPhoneDailyLimit: string; pricePerPart: string; lowBalanceThreshold: string
}

function toForm(s: SmsSettings): Form {
  return {
    isEnabled: s.isEnabled, email: s.email ?? '', senderId: s.senderId ?? '', registrationRequiresCode: s.registrationRequiresCode,
    loginByCodeEnabled: s.loginByCodeEnabled, passwordResetEnabled: s.passwordResetEnabled,
    loginRequiresConfirmedPhone: s.loginRequiresConfirmedPhone, disabledEvents: s.events.filter(e => !e.enabled).map(e => e.event), expiringSoonDays: String(s.expiringSoonDays),
    reminderHour: String(s.reminderHour), quietHoursStart: String(s.quietHoursStart), quietHoursEnd: String(s.quietHoursEnd),
    dailyLimit: String(s.dailyLimit), perPhoneDailyLimit: String(s.perPhoneDailyLimit),
    pricePerPart: s.pricePerPart === null ? '' : String(s.pricePerPart),
    lowBalanceThreshold: s.lowBalanceThreshold === null ? '' : String(s.lowBalanceThreshold),
  }
}

function statusOf(s: SmsSettings): { label: string; tone: Tone } {
  if (s.isActive && s.source === 'Log') return { label: 'Режим разработки: SMS пишутся в журнал', tone: 'blue' }
  if (s.isActive && s.lastCheck && !s.lastCheck.ok) return { label: 'Включено · проверка не прошла', tone: 'orange' }
  if (s.isActive) return { label: `Работает · ${s.provider}`, tone: 'green' }
  return { label: smsInactiveLabel[s.inactiveReason ?? ''] ?? 'Выключено', tone: s.inactiveReason === 'disabled' ? 'gray' : 'orange' }
}

const hours = Array.from({ length: 24 }, (_, h) => h)

function SmsSettingsForm({ initial, tab, onChanged }: { initial: SmsSettings; tab: 'connection' | 'notices'; onChanged(): void }) {
  const [current, setCurrent] = useState(initial)
  const [form, setForm] = useState(() => toForm(initial))
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)
  const [busy, setBusy] = useState(false)
  const [checking, setChecking] = useState(false)
  const [secretAction, setSecretAction] = useState<'set' | 'delete' | null>(null)
  const [testing, setTesting] = useState(false)
  const [showAudit, setShowAudit] = useState(false)
  const dirty = JSON.stringify(form) !== JSON.stringify(toForm(current))
  const status = statusOf(current)
  const set = <K extends keyof Form>(k: K, v: Form[K]) => setForm(f => ({ ...f, [k]: v }))

  function apply(next: SmsSettings) {
    setCurrent(next)
    setForm(toForm(next))
    onChanged()
  }

  async function save(e: FormEvent) {
    e.preventDefault()
    setBusy(true); setError(null); setSaved(false)
    const num = (v: string) => (v.trim() === '' ? null : Number(v))
    try {
      apply(await api<SmsSettings>('/api/admin/sms', {
        method: 'PUT',
        body: {
          isEnabled: form.isEnabled, email: form.email.trim() || null, senderId: form.senderId.trim() || null,
          registrationRequiresCode: form.registrationRequiresCode, loginByCodeEnabled: form.loginByCodeEnabled,
          passwordResetEnabled: form.passwordResetEnabled, loginRequiresConfirmedPhone: form.loginRequiresConfirmedPhone,
          disabledEvents: form.disabledEvents,
          expiringSoonDays: Number(form.expiringSoonDays), reminderHour: Number(form.reminderHour),
          quietHoursStart: Number(form.quietHoursStart), quietHoursEnd: Number(form.quietHoursEnd), dailyLimit: Number(form.dailyLimit),
          perPhoneDailyLimit: Number(form.perPhoneDailyLimit), pricePerPart: num(form.pricePerPart),
          lowBalanceThreshold: num(form.lowBalanceThreshold), version: current.version,
        },
      }))
      setSaved(true)
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  async function check() {
    setChecking(true); setError(null); setSaved(false)
    try { apply(await api<SmsSettings>('/api/admin/sms/check', { method: 'POST' })) } catch (err) { setError(errorMessage(err)) } finally { setChecking(false) }
  }

  const credentialsSet = (current.email || current.configEmail) && (current.secretReadable || current.configSecret)
  const saveBar = (
    <div className="form-actions">
      <span className="muted small">
        {current.updatedAt ? `Изменено ${fmtDateTime(current.updatedAt)}${current.updatedBy ? `, ${current.updatedBy}` : ''}` : 'Ещё не настраивалось'}
      </span>
      <Button type="button" variant="ghost" onClick={() => setShowAudit(v => !v)}>Журнал</Button>
      <Button type="submit" disabled={busy || !dirty} data-testid="sms-save">Сохранить</Button>
    </div>
  )

  return (
    <>
      <section className="card" aria-label="SMS-шлюз Eskiz">
        <div className="card-header">
          <div>
            <h2>{tab === 'connection' ? 'SMS-шлюз Eskiz' : 'Какие SMS отправлять'}</h2>
            <div className="muted small">
              {tab === 'connection'
                ? 'Коды подтверждения, напоминания об абонементах и сообщения клуба. SMS уходят через очередь: если Eskiz недоступен, повторяются автоматически и не мешают регистрации и оплате.'
                : 'Коды подтверждения и уведомления об аккаунте отправляются всегда. Остальные можно выключить.'}
            </div>
          </div>
          <Badge tone={status.tone}>{status.label}</Badge>
        </div>

        <form className="form" onSubmit={save}>
          <ErrorBanner message={error} />
          {saved && <div className="banner banner-success">Сохранено. Изменения уже действуют.</div>}
          {tab === 'connection' ? (
            <>
              {!current.encryptionConfigured && (
                <ErrorBanner message="На сервере не задан ключ шифрования Integrations__EncryptionKey: секретный ключ Eskiz сохранить нельзя (можно задать его переменной окружения ESKIZ_SECRET_KEY)." />
              )}
              <label className="check">
                <input type="checkbox" checked={form.isEnabled} data-testid="sms-enabled" onChange={e => set('isEnabled', e.target.checked)} />
                SMS включены
              </label>
              <div className="grid-2">
                <Field label="E-mail аккаунта Eskiz" hint={current.configEmail ? `Пусто — из настроек сервера: ${current.configEmail}` : 'Почта, с которой вы входите в кабинет notify.eskiz.uz.'}>
                  <input type="email" value={form.email} placeholder={current.configEmail ?? 'club@example.uz'} autoComplete="off"
                    data-testid="sms-email" onChange={e => set('email', e.target.value)} />
                </Field>
                <Field label="Отправитель (альфа-имя)" hint={`Утверждённое в Eskiz имя. Сейчас: ${current.effectiveSenderId}${current.effectiveSenderId === '4546' ? ' (стандартный номер Eskiz)' : ''}.`}>
                  <input value={form.senderId} maxLength={11} placeholder={current.configSenderId ?? '4546'} autoComplete="off"
                    data-testid="sms-sender" onChange={e => set('senderId', e.target.value)} />
                </Field>
              </div>

              <div className="secret-row">
                <div>
                  <div className="field-label">Секретный ключ SMS-шлюза</div>
                  {current.secretSet
                    ? <div><code data-testid="sms-secret-mask">{current.secretMask ?? '••••'}</code> <span className="muted small">задан {fmtDateTime(current.secretSetAt)}</span>
                        {!current.secretReadable && <div className="field-error">Не расшифровывается (сменён ключ шифрования сервера) — задайте заново.</div>}</div>
                    : current.configSecret ? <div className="muted">Задан в настройках сервера (ESKIZ_SECRET_KEY)</div>
                    : <div className="muted">Не задан</div>}
                  <div className="muted small">Пароль для API Eskiz: секретный ключ из кабинета (раздел API), а если его там нет — пароль, который Eskiz выдал вместе с e-mail. Хранится зашифрованным и не показывается.</div>
                </div>
                <div className="row-actions">
                  <Button type="button" variant="secondary" disabled={!current.encryptionConfigured} data-testid="sms-secret-set"
                    onClick={() => setSecretAction('set')}>{current.secretSet ? 'Заменить' : 'Задать ключ'}</Button>
                  {current.secretSet && <Button type="button" variant="ghost" onClick={() => setSecretAction('delete')}>Удалить</Button>}
                </div>
              </div>

              <div className="secret-row">
                <div>
                  <div className="field-label">Проверка подключения</div>
                  <div className="muted small">Вход в Eskiz с сохранёнными данными, баланс и список отправителей. SMS не отправляется.</div>
                </div>
                <div className="row-actions">
                  <Button type="button" variant="secondary" data-testid="sms-check" disabled={checking || dirty || !credentialsSet}
                    onClick={check}>{checking ? 'Проверяем…' : 'Проверить'}</Button>
                  <Button type="button" variant="secondary" data-testid="sms-test-open" disabled={dirty || !credentialsSet}
                    onClick={() => setTesting(true)}>Тестовое SMS</Button>
                </div>
              </div>
              {dirty && credentialsSet && <p className="muted small">Сохраните изменения, чтобы проверить их.</p>}
              {current.lastCheck && (
                <div className={`banner ${current.lastCheck.ok ? 'banner-success' : 'banner-error'}`} data-testid="sms-check-result" style={{ display: 'block' }}>
                  <b>{current.lastCheck.ok ? 'Подключение работает' : 'Подключение не работает'}</b> · {fmtDateTime(current.lastCheck.at)}
                  <div className="small" style={{ marginTop: 4, wordBreak: 'break-word' }}>{current.lastCheck.message}</div>
                </div>
              )}

              <div className="kv" style={{ margin: '8px 0' }}>
                <div><span>Баланс Eskiz</span><b>{current.balance === null ? '—' : fmtMoney(current.balance)}
                  {current.lowBalance && <> <Badge tone="red">Мало средств</Badge></>}
                  {current.balance !== null && current.balanceCheckedAt && <span className="muted small"> · обновлён {fmtDateTime(current.balanceCheckedAt)}</span>}</b></div>
                <div><span>Отчёты о доставке</span><b>{current.callbackConfigured
                  ? `приходят на ${current.callbackHost}`
                  : 'не настроены — статусы запрашиваются у Eskiz через 10 минут'}</b></div>
                {current.lastError && (
                  <div><span>Последняя ошибка</span><b className="field-error" style={{ wordBreak: 'break-word', textAlign: 'right' }}>{current.lastError}
                    <span className="muted small"> · {fmtDateTime(current.lastErrorAt)}</span></b></div>
                )}
              </div>

              <h3 className="section-title">Подтверждение номера кодом в приложении</h3>
              <p className="muted small">
                Код приходит по SMS или в Telegram (вкладка «Telegram»). Включайте, когда тексты кодов утверждены в Eskiz (или включён
                Telegram) и вышла версия приложения с вводом кода: старые версии приложения код ввести не смогут.
              </p>
              <label className="check"><input type="checkbox" checked={form.registrationRequiresCode} data-testid="sms-reg-code"
                onChange={e => set('registrationRequiresCode', e.target.checked)} /> Регистрация только с подтверждением номера кодом</label>
              <label className="check"><input type="checkbox" checked={form.loginRequiresConfirmedPhone} data-testid="sms-login-confirm"
                onChange={e => set('loginRequiresConfirmedPhone', e.target.checked)} /> При входе — подтвердить номер, если он ещё не подтверждён
                (один раз; клиенты и тренеры, администраторов не касается)</label>
              <label className="check"><input type="checkbox" checked={form.loginByCodeEnabled}
                data-testid="sms-login-code"
                onChange={e => set('loginByCodeEnabled', e.target.checked)} /> Вход по коду из SMS или Telegram (вместо пароля)</label>
              <label className="check"><input type="checkbox" checked={form.passwordResetEnabled}
                onChange={e => set('passwordResetEnabled', e.target.checked)} /> «Забыли пароль?» — восстановление по коду</label>
            </>
          ) : (
            <NoticesFields current={current} form={form} set={set} />
          )}
          {saveBar}
        </form>
        {showAudit && <SmsAudit version={current.version} />}
      </section>

      {tab === 'connection' && <StatsCard settings={current} />}
      {secretAction && (
        <SecretModal kind={secretAction} onClose={() => setSecretAction(null)}
          onDone={next => { setSecretAction(null); setCurrent(next); setForm(f => ({ ...f })); onChanged() }} />
      )}
      {testing && <TestModal onClose={() => setTesting(false)} />}
    </>
  )
}

function NoticesFields({ current, form, set }: {
  current: SmsSettings; form: Form; set<K extends keyof Form>(k: K, v: Form[K]): void
}) {
  const categories: SmsCategory[] = ['Otp', 'Transactional', 'Service', 'Marketing']
  const toggle = (event: SmsEvent, on: boolean) =>
    set('disabledEvents', on ? form.disabledEvents.filter(e => e !== event) : [...form.disabledEvents, event])
  return (
    <>
      {categories.map(cat => (
        <div key={cat}>
          <h3 className="section-title">{smsCategoryLabel[cat]}</h3>
          {current.events.filter(e => e.category === cat && e.event !== 'Test').map(e => (
            <label key={e.event} className="check" data-testid={`sms-event-${e.event}`}>
              <input type="checkbox" checked={!e.canDisable || !form.disabledEvents.includes(e.event)} disabled={!e.canDisable}
                onChange={ev => toggle(e.event, ev.target.checked)} />
              {smsEventLabel[e.event]}
              {!e.canDisable && <span className="muted small">· всегда</span>}
              {!e.wired && <span className="muted small">· сработает, когда появятся онлайн-оплаты (Click, Payme)</span>}
            </label>
          ))}
        </div>
      ))}

      <h3 className="section-title">Время отправки</h3>
      <div className="grid-2">
        <Field label="Напомнить об окончании абонемента за, дней" hint="Плюс отдельное напоминание накануне и SMS на следующий день после окончания.">
          <input type="number" min={2} max={14} value={form.expiringSoonDays} onChange={e => set('expiringSoonDays', e.target.value)} />
        </Field>
        <Field label="Час напоминаний (время клуба)">
          <select value={form.reminderHour} onChange={e => set('reminderHour', e.target.value)}>
            {hours.map(h => <option key={h} value={h}>{String(h).padStart(2, '0')}:00</option>)}
          </select>
        </Field>
        <Field label="Тихие часы: с" hint="Кроме кодов и уведомлений об аккаунте. 0–0 — без тихих часов.">
          <select value={form.quietHoursStart} onChange={e => set('quietHoursStart', e.target.value)}>
            {hours.map(h => <option key={h} value={h}>{String(h).padStart(2, '0')}:00</option>)}
          </select>
        </Field>
        <Field label="до">
          <select value={form.quietHoursEnd} onChange={e => set('quietHoursEnd', e.target.value)}>
            {hours.map(h => <option key={h} value={h}>{String(h).padStart(2, '0')}:00</option>)}
          </select>
        </Field>
      </div>

      <h3 className="section-title">Лимиты и расходы</h3>
      <div className="grid-2">
        <Field label="SMS в день на весь клуб" hint="Кроме кодов. Остальные уйдут на следующий день. 0 — без лимита.">
          <input type="number" min={0} max={100000} value={form.dailyLimit} onChange={e => set('dailyLimit', e.target.value)} />
        </Field>
        <Field label="SMS в день на один номер" hint="Кроме кодов (у них свои ограничения).">
          <input type="number" min={1} max={50} value={form.perPhoneDailyLimit} onChange={e => set('perPhoneDailyLimit', e.target.value)} />
        </Field>
        <Field label="Цена одной SMS-части, сум" hint="Для оценки расходов. Пусто — не считать.">
          <input type="number" min={0} step={0.01} value={form.pricePerPart} onChange={e => set('pricePerPart', e.target.value)} />
        </Field>
        <Field label="Предупреждать, если баланс меньше, сум">
          <input type="number" min={0} value={form.lowBalanceThreshold} onChange={e => set('lowBalanceThreshold', e.target.value)} />
        </Field>
      </div>
    </>
  )
}

function StatsCard({ settings }: { settings: SmsSettings }) {
  const s = settings.stats
  return (
    <section className="card" aria-label="Статистика SMS" data-testid="sms-stats">
      <div className="card-header"><h2>Статистика</h2></div>
      <div className="stats secondary">
        <div className="stat"><div className="stat-value">{s.today.total}</div><div className="stat-label">SMS сегодня</div></div>
        <div className="stat"><div className="stat-value">{s.today.delivered}</div><div className="stat-label">доставлено сегодня</div></div>
        <div className="stat"><div className={`stat-value ${s.today.failed > 0 ? 'accent' : ''}`}>{s.today.failed}</div><div className="stat-label">ошибок сегодня</div></div>
        <div className="stat"><div className="stat-value">{s.queued}</div><div className="stat-label">в очереди{s.unknown > 0 ? `, ${s.unknown} уточняются` : ''}</div></div>
      </div>
      <p className="small">
        За месяц: {s.month.total} SMS ({s.monthParts} частей), принято Eskiz — {s.month.accepted}, доставлено — {s.month.delivered},
        не доставлено — {s.month.failed}.
        {' '}Расходы: {s.monthEstimatedCost === null ? 'укажите цену части во вкладке «Уведомления» для оценки' : `≈ ${fmtMoney(s.monthEstimatedCost)} (оценка)`}
        {s.monthReportedCost > 0 && `, по данным Eskiz — ${fmtMoney(s.monthReportedCost)}`}.
      </p>
      <p className="muted small">«Принято Eskiz» — сообщение взято в отправку; «Доставлено» — оператор подтвердил получение на телефоне.</p>
      {s.byEvent.length > 0 && (
        <table className="table compact">
          <thead><tr><th>За 30 дней</th><th>Всего</th><th>Доставлено</th><th>Ошибки</th></tr></thead>
          <tbody>
            {s.byEvent.map(e => (
              <tr key={e.event}><td>{smsEventLabel[e.event]}</td><td>{e.total}</td><td>{e.delivered}</td><td>{e.failed}</td></tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  )
}

function SecretModal({ kind, onClose, onDone }: { kind: 'set' | 'delete'; onClose(): void; onDone(next: SmsSettings): void }) {
  const [value, setValue] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  async function submit(e: FormEvent) {
    e.preventDefault()
    setBusy(true); setError(null)
    try {
      onDone(await api<SmsSettings>('/api/admin/sms/secret', kind === 'set' ? { method: 'PUT', body: { value } } : { method: 'DELETE' }))
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  return (
    <Modal title={kind === 'set' ? 'Секретный ключ Eskiz' : 'Удалить ключ Eskiz?'} onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        {kind === 'set' ? (
          <Field label="Ключ" hint="Кабинет notify.eskiz.uz → настройки API. Сохраняется зашифрованным, видны только последние 4 символа.">
            <input type="password" value={value} onChange={e => setValue(e.target.value)} required minLength={8} maxLength={512}
              autoComplete="off" autoFocus spellCheck={false} data-testid="sms-secret-input" />
          </Field>
        ) : <p>Ключ будет удалён. SMS перестанут отправляться, пока ключ не задан снова (или задан в настройках сервера).</p>}
        <div className="form-actions">
          <Button type="button" variant="secondary" onClick={onClose}>Отмена</Button>
          <Button type="submit" variant={kind === 'set' ? 'primary' : 'danger'} disabled={busy} data-testid="sms-secret-save">
            {kind === 'set' ? 'Сохранить ключ' : 'Удалить'}
          </Button>
        </div>
      </form>
    </Modal>
  )
}

function TestModal({ onClose }: { onClose(): void }) {
  const [phone, setPhone] = useState('+998')
  const [mode, setMode] = useState<'provider' | 'template' | 'custom'>('provider')
  const [text, setText] = useState('')
  const [language, setLanguage] = useState<'ru' | 'uz'>('ru')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<SmsMessage | null>(null)

  async function submit(e: FormEvent) {
    e.preventDefault()
    if (!window.confirm('Отправить настоящее SMS? Оно оплачивается с баланса Eskiz.')) return
    setBusy(true); setError(null); setResult(null)
    try {
      setResult(await api<SmsMessage>('/api/admin/sms/test', {
        method: 'POST',
        body: { phone, language, providerTestText: mode === 'provider', text: mode === 'custom' ? text : null },
      }))
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  return (
    <Modal title="Тестовое SMS" onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        <Field label="Номер телефона"><input value={phone} onChange={e => setPhone(e.target.value)} required data-testid="sms-test-phone" /></Field>
        <Field label="Текст">
          <select value={mode} onChange={e => setMode(e.target.value as typeof mode)}>
            <option value="provider">Тестовый текст Eskiz (работает и в тестовом режиме аккаунта)</option>
            <option value="template">Шаблон «Тестовое SMS»</option>
            <option value="custom">Свой текст</option>
          </select>
        </Field>
        {mode === 'custom' && <Field label="Свой текст" hint="Eskiz доставит его, только если он совпадает с утверждённым шаблоном.">
          <textarea value={text} onChange={e => setText(e.target.value)} maxLength={500} rows={3} required /></Field>}
        <Field label="Язык">
          <select value={language} onChange={e => setLanguage(e.target.value as 'ru' | 'uz')}>
            <option value="ru">Русский</option><option value="uz">O‘zbekcha</option>
          </select>
        </Field>
        {result && (
          <div className={`banner ${result.status === 'Failed' ? 'banner-error' : 'banner-success'}`} data-testid="sms-test-result" style={{ display: 'block' }}>
            <Badge tone={smsStatusTone[result.status]}>{smsStatusLabel[result.status]}</Badge> {result.text}
            {smsError(result.errorCode, result.error) && <div className="small">{smsError(result.errorCode, result.error)}</div>}
            {result.status === 'Sent' && <div className="muted small">Статус доставки появится в «Истории».</div>}
          </div>
        )}
        <div className="form-actions">
          <Button type="button" variant="secondary" onClick={onClose}>Закрыть</Button>
          <Button type="submit" disabled={busy} data-testid="sms-test-send">{busy ? 'Отправляем…' : 'Отправить'}</Button>
        </div>
      </form>
    </Modal>
  )
}

const auditAction: Record<string, string> = {
  telegram_settings_updated: 'Telegram: изменены настройки', telegram_token_set: 'Telegram: задан токен',
  telegram_token_replaced: 'Telegram: заменён токен', telegram_token_removed: 'Telegram: удалён токен',
  telegram_checked: 'Telegram: проверка токена', telegram_test_sent: 'Telegram: тестовый код',
  sms_settings_updated: 'Изменены настройки', sms_secret_set: 'Задан ключ', sms_secret_replaced: 'Заменён ключ',
  sms_secret_removed: 'Удалён ключ', sms_checked: 'Проверка подключения', sms_test_sent: 'Тестовое SMS',
  sms_template_updated: 'Изменён шаблон', sms_client_message: 'SMS клиенту', sms_broadcast: 'Рассылка',
}

function SmsAudit({ version }: { version: number }) {
  const { data, error, loading, reload } = useAsync(() => api<AuditEntry[]>('/api/admin/sms/audit'), [version])
  return (
    <DataState loading={loading} error={error} empty={!!data && data.length === 0} onRetry={reload}>
      <table className="table compact">
        <tbody>
          {data?.map((a, i) => (
            <tr key={i}>
              <td className="muted small">{fmtDateTime(a.createdAt)}</td>
              <td>{auditAction[a.action] ?? a.action}</td>
              <td className="small wrap">{a.details}</td>
              <td className="muted small">{a.userName}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </DataState>
  )
}
