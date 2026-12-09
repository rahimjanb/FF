import { useCallback, useEffect, useState } from 'react'
import { ApiError } from '../api/client'

/** Loads data and re-runs when `deps` change. `reload` re-fetches after a mutation. */
export function useAsync<T>(load: () => Promise<T>, deps: unknown[]) {
  const [data, setData] = useState<T | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const [nonce, setNonce] = useState(0)

  useEffect(() => {
    let cancelled = false
    setLoading(true)
    setError(null)
    load()
      .then(d => { if (!cancelled) setData(d) })
      .catch(e => { if (!cancelled) setError(errorMessage(e)) })
      .finally(() => { if (!cancelled) setLoading(false) })
    return () => { cancelled = true }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [...deps, nonce])

  const reload = useCallback(() => setNonce(n => n + 1), [])
  return { data, error, loading, reload }
}

const codeMessages: Record<string, string> = {
  phone_taken: 'Пользователь с таким номером уже существует.',
  photo_invalid_format: 'Загрузите изображение JPEG, PNG или WebP.',
  photo_too_large: 'Фото должно быть не больше 2 МБ.',
  membership_overlap: 'У клиента уже есть абонемент на эти даты.',
  plan_inactive: 'Этот план абонемента отключён.',
  plan_name_taken: 'План с таким названием уже существует.',
  no_active_membership: 'У клиента нет действующего абонемента на эту дату.',
  request_not_pending: 'Заявка уже обработана.',
  invalid_credentials: 'Неверный номер телефона или пароль.',
  account_locked: 'Слишком много попыток входа. Попробуйте позже.',
  account_blocked: 'Аккаунт заблокирован.',
  trainer_not_found: 'Тренер не найден или неактивен.',
  validation_failed: 'Проверьте правильность заполнения полей.',
  too_many_requests: 'Слишком много запросов. Подождите минуту.',
  invalid_password: 'Текущий пароль указан неверно.',
  password_unchanged: 'Новый пароль должен отличаться от текущего.',
  password_change_required: 'Сначала смените временный пароль.',
  ai_key_missing: 'Сначала задайте API-ключ выбранного провайдера.',
  invalid_ai_key: 'Ключ выглядит неполным: скопируйте его целиком (без пробелов).',
  ai_key_wrong_provider: 'Это ключ другого провайдера: ключи OpenAI начинаются с «sk-», ключи Claude — с «sk-ant-».',
  ai_key_in_use: 'Этот ключ сейчас используется. Выключите ИИ или выберите другого провайдера, затем удаляйте.',
  invalid_ai_model: 'Название модели указано неверно.',
  unknown_ai_provider: 'Неизвестный провайдер ИИ.',
  integration_incomplete: 'Заполните все поля выбранного режима, затем включайте интеграцию.',
  sms_credentials_missing: 'Сначала укажите e-mail и секретный ключ Eskiz.',
  sms_secret_unreadable: 'Секретный ключ Eskiz не расшифровывается (сменён ключ шифрования сервера) — задайте его заново.',
  sms_key_in_use: 'Ключ сейчас используется. Выключите SMS, затем удаляйте.',
  sms_not_configured: 'SMS выключены или не настроены.',
  telegram_token_missing: 'Сначала задайте токен Telegram Gateway.',
  telegram_token_unreadable: 'Токен Telegram Gateway не расшифровывается: задайте его заново.',
  telegram_token_in_use: 'Сначала выключите коды в Telegram, потом удаляйте токен.',
  invalid_token: 'Токен в неверном формате: скопируйте его целиком из настроек аккаунта Telegram Gateway.',
  sms_not_sent: 'SMS не поставлено в очередь: аккаунт клиента неактивен или сообщения клуба выключены.',
  sms_test_limit: 'Не больше 10 тестовых SMS в час.',
  sms_provider_error: 'Eskiz вернул ошибку. Повторите позже.',
  sms_no_recipients: 'Ни один клиент не дал согласие на рекламные SMS.',
  sms_too_many_recipients: 'Слишком много получателей для одной рассылки.',
  sms_broadcast_too_soon: 'Рассылка возможна не чаще одного раза в сутки.',
  template_unknown_variables: 'В тексте есть неизвестные переменные. Используйте только перечисленные.',
  template_code_missing: 'Текст с кодом должен содержать {Code}.',
  invalid_email: 'E-mail указан неверно.',
  invalid_sender: 'Отправитель: до 11 латинских букв, цифр, пробелов, точек или дефисов.',
  invalid_quiet_hours: 'Тихие часы должны начинаться и заканчиваться в разные часы (0–0 — выключены).',
  integration_enabled: 'Сначала выключите интеграцию, потом удаляйте ключ активного режима.',
  encryption_not_configured: 'На сервере не задан ключ шифрования (Integrations__EncryptionKey). Секреты и пароли терминалов сохранить нельзя.',
  invalid_field: 'Значение поля в неверном формате.',
  invalid_secret: 'Ключ в неверном формате: 8–256 символов без пробелов.',
  unknown_field: 'Это поле нельзя изменить таким способом.',
  freeze_in_past: 'Заморозка не может начинаться в прошлом.',
  freeze_too_long: 'Одна заморозка — не дольше 30 дней.',
  freeze_not_available: 'Заморозка доступна только для абонементов от 6 месяцев.',
  freeze_limit_reached: 'Все заморозки этого абонемента уже использованы.',
  media_invalid_format: 'Загрузите фото JPEG, PNG, WebP или видео MP4, MOV.',
  media_too_large: 'Файл слишком большой: ограничения указаны в окне баннера.',
  banner_media_limit: 'В баннере может быть не больше 20 фото и видео.',
  invalid_telegram: 'Telegram: 5–32 латинские буквы, цифры или «_», например @coach_aziz.',
  invalid_instagram: 'Instagram: до 30 латинских букв, цифр, точек или «_», например @coach.aziz.',
  freeze_outside_membership: 'Заморозка должна начинаться в период действия абонемента.',
  freeze_exists: 'У абонемента уже есть текущая или запланированная заморозка.',
  not_frozen: 'Абонемент не заморожен.',
  membership_not_active: 'Заморозить можно только действующий абонемент.',
  membership_expired: 'Абонемент уже закончился.',
  invalid_dates: 'Дата окончания раньше даты начала.',
  invalid_start_date: 'Дата начала должна быть не раньше сегодняшней и не дальше года.',
  start_date_out_of_range: 'Дата начала должна быть в пределах года от сегодняшнего дня.',
  not_found: 'Запись не найдена: возможно, её удалили. Обновите страницу.',
  membership_request_not_pending: 'Заявка уже обработана.',
  visit_undo_expired: 'Отменить можно только вход, отмеченный не более 15 минут назад.',
  visit_in_future: 'Время посещения не может быть в будущем.',
  client_blocked: 'Аккаунт клиента заблокирован: посещение не отмечается. Сначала разблокируйте клиента.',
  invalid_range: 'Дата «по» должна быть не раньше даты «с», период — не больше 366 дней.',
  unknown_id: 'Список изменился: обновите страницу и повторите.',
  concurrency_conflict: 'Настройки изменил кто-то другой. Обновите страницу и повторите.',
  face_consent_required: 'Отметьте согласие клиента на обработку фото лица.',
  face_invalid_format: 'Нужно фото в формате JPEG.',
  face_too_large: 'Фото должно быть не больше 200 КБ.',
  face_bad_size: 'Фото должно быть от 240 до 4096 пикселей по каждой стороне.',
  device_password_required: 'Укажите пароль учётной записи терминала.',
  invalid_device_address: 'Укажите IP-адрес или имя терминала, например 192.168.1.64.',
  device_inactive: 'Терминал выключен. Включите его в настройках, чтобы синхронизировать.',
  // Generic answers (status codes without a business code) — the server's English titles must not reach the screen.
  unauthorized: 'Сессия истекла. Войдите снова.',
  invalid_refresh_token: 'Сессия истекла. Войдите снова.',
  forbidden: 'Недостаточно прав для этого действия.',
  conflict: 'Запись конфликтует с существующей. Обновите страницу и повторите.',
  bad_request: 'Некорректный запрос. Обновите страницу и повторите.',
  internal_error: 'Ошибка на сервере. Повторите попытку позже.',
  invalid_status: 'Удалить клиента можно только кнопкой «Удалить аккаунт».',
  client_deleted: 'Аккаунт клиента удалён — изменить его нельзя. Обновите страницу.',
  trainer_not_accepting: 'Тренер сейчас не принимает новых клиентов.',
  already_assigned: 'Этот тренер уже закреплён за клиентом.',
  trainer_assigned: 'За клиентом уже закреплён тренер.',
  invalid_code: 'Код не распознан. Это не QR-пропуск клуба или он повреждён.',
}

/**
 * The API describes errors in English for developers (`title`); the panel shows a Russian text by the stable `code`,
 * or, for a code it does not know, by the HTTP status — never the English text.
 */
const statusMessages: Record<number, string> = {
  400: 'Проверьте правильность заполнения полей.',
  401: 'Сессия истекла. Войдите снова.',
  403: 'Недостаточно прав для этого действия.',
  404: 'Не найдено: запись могла быть удалена. Обновите страницу.',
  409: 'Данные изменились или конфликтуют с уже существующими. Обновите страницу и повторите.',
  413: 'Файл слишком большой.',
  429: 'Слишком много запросов. Подождите минуту.',
}

const hasCyrillic = (s: string) => /[А-Яа-яЁё]/.test(s)

export function errorMessage(e: unknown): string {
  if (e instanceof ApiError) {
    const known = codeMessages[e.code]
    if (known) return known
    // Errors composed by the panel itself (network failure, "only for administrators") are already in Russian.
    if (hasCyrillic(e.message)) return e.message
    if (e.status >= 500) return 'Ошибка на сервере. Повторите попытку позже.'
    return statusMessages[e.status] ?? `Ошибка ${e.status}. Повторите попытку.`
  }
  return 'Непредвиденная ошибка.'
}

/** Server validation messages (ASP.NET defaults and the API's own attributes, always in English) in Russian. */
const fieldMessages: [RegExp, (m: RegExpMatchArray) => string][] = [
  [/^The .+ field is required\.$/, () => 'Заполните поле.'],
  [/^The field .+ must be a string(?: or array type)? with a minimum length of (\d+) and a maximum length of (\d+)\.$/,
    m => m[1] === '1' ? `Не более ${m[2]} символов.` : `От ${m[1]} до ${m[2]} символов.`],
  [/^The field .+ must be a string(?: or array type)? with a maximum length of (\d+)\.$/, m => `Не более ${m[1]} символов.`],
  [/^The field .+ must be between (\S+) and (\S+)\.$/, m => `Допустимо от ${m[1]} до ${m[2]}.`],
  [/^The .+ field is not a valid e-mail address\.$/, () => 'Неверный адрес e-mail.'],
  [/^The value '.*' is not valid/, () => 'Неверное значение.'],
  [/^Invalid phone number\.$/, () => 'Неверный номер телефона, например +998 90 123 45 67.'],
  [/^Password must be 8-128 characters/, () => 'Не менее 8 символов, буквы и цифры.'],
  [/^Date must be in the past\.$/, () => 'Дата должна быть в прошлом.'],
  [/^Visit limit is required for limited plans\.$/, () => 'Укажите лимит посещений.'],
  [/^Unlimited plans must not have a visit limit\.$/, () => 'У безлимитного плана не бывает лимита посещений.'],
  // Fallbacks for wordings not matched above.
  [/maximum length of '?(\d+)'?/, m => `Не более ${m[1]} символов.`],
  [/minimum length of '?(\d+)'?/, m => `Не короче ${m[1]} символов.`],
  [/could not be converted|is an invalid/, () => 'Значение в неверном формате.'],
]

/** Russian text for a field message of the API's model validation; English never reaches the screen. */
export function fieldMessage(message: string): string {
  if (hasCyrillic(message)) return message
  for (const [pattern, text] of fieldMessages) {
    const m = message.match(pattern)
    if (m) return text(m)
  }
  return 'Значение в неверном формате.'
}

/** Per-field messages keyed by the camelCase field name (JSON paths like `$.experienceYears` are reduced to the name). */
export function fieldErrors(e: unknown): Record<string, string> {
  if (!(e instanceof ApiError)) return {}
  const out: Record<string, string> = {}
  for (const [k, v] of Object.entries(e.fields)) {
    const name = k.replace(/^\$\./, '').split('.').pop() ?? k
    out[name.charAt(0).toLowerCase() + name.slice(1)] = fieldMessage(v[0] ?? '')
  }
  return out
}
