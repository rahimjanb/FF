// The server stores what went wrong with a face terminal as an English text (HikvisionTerminal, AccessSyncService):
// it is part of the device's own diagnostics. The panel shows it in Russian; unknown texts are shown as they are.

const rules: [RegExp, (m: RegExpMatchArray) => string][] = [
  [/^No connection: (.*)$/s, m => `Нет связи с терминалом: адрес недоступен с сервера или терминал выключен (${m[1]}).`],
  [/^Timed out\.?$/, () => 'Терминал не ответил вовремя. Проверьте, что он включён и доступен из сети сервера.'],
  [/^Wrong login or password, or the account is locked on the device\.?$/,
    () => 'Неверный логин или пароль терминала, либо учётная запись заблокирована на самом терминале.'],
  [/^The device account has no permission for this\.?$/, () => 'У учётной записи терминала нет прав на это действие — нужен администратор терминала.'],
  [/^The device password is not set or cannot be decrypted; enter it again\.?$/,
    () => 'Пароль терминала не задан или не расшифровывается (сменён ключ сервера). Введите его заново в настройках терминала.'],
  [/^Not supported: (.*)$/s, m => `Терминал не поддерживает эту функцию (${m[1]}).`],
  [/^Device error (\d+)\.?$/, m => `Внутренняя ошибка терминала (${m[1]}). Повторите позже или перезагрузите терминал.`],
  [/^HTTP (\d+)$/, m => `Терминал отклонил запрос (HTTP ${m[1]}).`],
  [/^Refused by the device \(status (.*)\)\.?$/, m => `Терминал отклонил запрос (код ${m[1]}).`],
]

export function terminalErrorText(message: string): string {
  const text = message.trim()
  for (const [pattern, render] of rules) {
    const m = text.match(pattern)
    if (m) return render(m)
  }
  return text
}
