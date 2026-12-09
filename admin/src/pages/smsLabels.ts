import type { MessageChannel, SmsCategory, SmsEvent, SmsStatus } from '../api/types'
import type { Tone } from '../lib/format'

export const smsEventLabel: Record<SmsEvent, string> = {
  RegistrationOtp: 'Код при регистрации',
  LoginOtp: 'Код для входа',
  PasswordResetOtp: 'Код для сброса пароля',
  PhoneChangeOtp: 'Код для смены номера',
  PhoneConfirmationOtp: 'Код подтверждения номера',
  SubscriptionPurchased: 'Абонемент оформлен',
  SubscriptionRenewed: 'Абонемент продлён',
  SubscriptionExpiringSoon: 'Абонемент скоро закончится',
  SubscriptionExpiresTomorrow: 'Абонемент заканчивается завтра',
  SubscriptionExpired: 'Абонемент закончился',
  SubscriptionFrozen: 'Абонемент заморожен',
  SubscriptionUnfrozen: 'Заморозка завершена',
  PaymentSucceeded: 'Оплата прошла',
  PaymentFailed: 'Оплата не прошла',
  PaymentRefunded: 'Возврат оплаты',
  RecurringPaymentSucceeded: 'Автосписание прошло',
  RecurringPaymentFailed: 'Автосписание не прошло',
  FirstVisit: 'Первое посещение',
  ImportantVisitNotification: 'Последнее посещение по абонементу',
  AdminNotification: 'Сообщение от клуба',
  ImportantAccountNotification: 'Важное об аккаунте',
  Marketing: 'Рекламная рассылка',
  Test: 'Тестовое SMS',
}

export const smsCategoryLabel: Record<SmsCategory, string> = {
  Otp: 'Коды подтверждения',
  Transactional: 'Абонементы, оплаты и посещения',
  Service: 'Сообщения клуба и аккаунт',
  Marketing: 'Реклама',
}

export const smsStatusLabel: Record<SmsStatus, string> = {
  Queued: 'В очереди',
  Sending: 'Отправляется',
  Unknown: 'Уточняется',
  Sent: 'Принято Eskiz',
  Delivered: 'Доставлено',
  Failed: 'Не доставлено',
  Cancelled: 'Не отправлено',
  Expired: 'Просрочено',
}

export const smsStatusTone: Record<SmsStatus, Tone> = {
  Queued: 'gray', Sending: 'blue', Unknown: 'orange', Sent: 'blue', Delivered: 'green', Failed: 'red', Cancelled: 'gray', Expired: 'gray',
}

export const smsErrorLabel: Record<string, string> = {
  template_not_approved: 'текст не утверждён в Eskiz',
  phone_daily_limit: 'достигнут лимит SMS на номер в день',
  undelivered: 'оператор не доставил',
  provider_rejected: 'Eskiz отклонил сообщение',
  insufficient_balance: 'на балансе Eskiz нет средств',
  network_error: 'нет связи с Eskiz',
  timeout: 'Eskiz не ответил вовремя',
  provider_unavailable: 'Eskiz временно недоступен',
  provider_timeout: 'Eskiz не ответил вовремя',
  rate_limited: 'Eskiz ограничил частоту запросов',
  auth_failed: 'Eskiz не принял e-mail или ключ',
  unknown_outcome: 'не удалось проверить, отправлено ли; повтор не делался',
  expired: 'не отправлено вовремя',
  payload_lost: 'код потерян при перезапуске сервера',
  no_request_id: 'Eskiz ответил без номера сообщения',
}

export const smsInactiveLabel: Record<string, string> = {
  disabled: 'SMS выключены',
  credentials_missing: 'Не указаны e-mail и секретный ключ Eskiz',
  secret_unreadable: 'Секретный ключ не расшифровывается: задайте его заново',
}

export const providerTemplateStatus: Record<string, { label: string; tone: Tone }> = {
  moderation: { label: 'На модерации', tone: 'orange' },
  inproccess: { label: 'В процессе', tone: 'orange' },
  service: { label: 'Сервисный', tone: 'green' },
  reklama: { label: 'Рекламный', tone: 'blue' },
  rejected: { label: 'Отказано', tone: 'red' },
}

/** The same codes for a code sent to Telegram (Telegram Gateway instead of Eskiz). */
export const telegramErrorLabel: Record<string, string> = {
  provider_rejected: 'Telegram не принял код (например, у номера нет Telegram)',
  undelivered: 'не доставлен в Telegram вовремя (Telegram вернёт оплату)',
  insufficient_balance: 'на балансе Telegram Gateway нет средств',
  network_error: 'нет связи с Telegram Gateway',
  timeout: 'Telegram Gateway не ответил вовремя',
  provider_unavailable: 'Telegram Gateway временно недоступен',
  rate_limited: 'Telegram Gateway ограничил частоту запросов',
  auth_failed: 'Telegram Gateway не принял токен',
  provider_exception: 'ошибка при отправке в Telegram',
}

export const telegramInactiveLabel: Record<string, string> = {
  disabled: 'Выключено',
  token_missing: 'Не задан токен Telegram Gateway',
  token_unreadable: 'Токен не расшифровывается: задайте его заново',
}

/** Marker the server adds when a code Telegram refused went out by SMS. */
const sentBySms = 'The code was sent by SMS instead.'

export function smsError(code: string | null, error: string | null, channel?: MessageChannel): string | null {
  if (!code) return null
  const label = (channel === 'Telegram' ? telegramErrorLabel[code] : undefined) ?? smsErrorLabel[code] ?? error ?? code
  return channel === 'Telegram' && error?.includes(sentBySms) ? `${label} · код отправлен по SMS` : label
}
