import { expect, test, type Page } from '@playwright/test'

// Settings → SMS against a REAL running backend in Development (SMS go to the server log, nothing is sent to Eskiz).
// Requires ADMIN_PHONE / ADMIN_PASSWORD of an administrator allowed to manage integrations.
const adminPhone = process.env.ADMIN_PHONE
const adminPassword = process.env.ADMIN_PASSWORD

test.skip(!adminPhone || !adminPassword, 'Set ADMIN_PHONE and ADMIN_PASSWORD')

async function signIn(page: Page) {
  await page.goto('/login')
  await page.getByLabel('Номер телефона').fill(adminPhone!)
  await page.getByLabel('Пароль').fill(adminPassword!)
  await page.getByRole('button', { name: 'Войти' }).click()
  await expect(page.getByRole('heading', { name: 'Обзор' })).toBeVisible()
}

async function openSms(page: Page) {
  await signIn(page)
  await page.getByRole('link', { name: 'Настройки' }).click()
  await page.getByRole('link', { name: 'SMS', exact: true }).click()
  await expect(page.getByRole('heading', { name: 'SMS-шлюз Eskiz' })).toBeVisible()
}

test('sms: limits are saved and the secret key is never shown', async ({ page }) => {
  await openSms(page)
  await expect(page.getByTestId('sms-secret-set')).toBeVisible()
  await page.getByRole('tab', { name: 'Уведомления' }).click()
  const limit = page.getByLabel('SMS в день на один номер')
  const before = await limit.inputValue()
  await limit.fill(before === '7' ? '6' : '7')
  await page.getByTestId('sms-save').click()
  await expect(page.getByText('Сохранено. Изменения уже действуют.')).toBeVisible()
  await limit.fill(before)
  await page.getByTestId('sms-save').click()
  await expect(page.getByText('Сохранено. Изменения уже действуют.')).toBeVisible()
  await expect(limit).toHaveValue(before)
  // Codes cannot be switched off.
  await expect(page.getByTestId('sms-event-LoginOtp').getByRole('checkbox')).toBeDisabled()
})

test('sms: an edited template loses its approval until it is approved again', async ({ page }) => {
  await openSms(page)
  await page.getByRole('tab', { name: 'Шаблоны' }).click()
  const row = page.getByTestId('sms-template-FirstVisit-ru')
  await row.getByRole('button', { name: 'Изменить' }).click()
  const text = page.getByTestId('sms-template-text')
  const original = await text.inputValue()
  await page.getByTestId('sms-template-approved').check()
  await text.fill(original + ' До встречи!')
  await expect(page.getByTestId('sms-template-approved')).not.toBeChecked()
  await page.getByTestId('sms-template-save').click()
  await expect(row).toContainText('До встречи!')
  await expect(row).toContainText('Не утверждён')

  await row.getByRole('button', { name: 'Изменить' }).click()
  await page.getByRole('button', { name: 'Текст по умолчанию' }).click()
  await page.getByTestId('sms-template-save').click()
  await expect(row).not.toContainText('До встречи!')
})

test('sms: a message to a client appears in the client history and in the SMS history', async ({ page }) => {
  await signIn(page)
  await page.getByRole('link', { name: 'Клиенты' }).click()
  await page.locator('table tbody tr a').first().click()
  const text = `Проверка e2e ${Date.now()}`
  await page.getByTestId('client-sms-open').click()
  await page.getByTestId('client-sms-text').fill(text)
  await page.getByTestId('client-sms-send').click()
  await expect(page.getByTestId('sms-row').filter({ hasText: text })).toBeVisible()

  await page.getByRole('link', { name: 'Настройки' }).click()
  await page.getByRole('link', { name: 'SMS', exact: true }).click()
  await page.getByRole('tab', { name: 'История' }).click()
  await expect(page.getByTestId('sms-history').getByTestId('sms-row').filter({ hasText: text })).toBeVisible()
})

test('sms: codes in Telegram are switched on and off, the token is write-only', async ({ page }) => {
  await openSms(page)
  await page.getByRole('tab', { name: 'Telegram' }).click()
  const card = page.getByTestId('telegram-settings')
  await expect(card.getByRole('heading', { name: 'Коды в Telegram' })).toBeVisible()

  // Without a token, Development writes the codes to the server log: nothing reaches Telegram.
  await page.getByTestId('tg-enabled').check()
  await page.getByTestId('tg-save').click()
  await expect(card.getByText('Сохранено. Изменения уже действуют.')).toBeVisible()
  await expect(card.getByText('Режим разработки: коды пишутся в журнал')).toBeVisible()

  // The token is stored and only its last characters come back.
  await page.getByTestId('tg-token-set').click()
  await page.getByTestId('tg-token-input').fill('AAE-e2e-telegram-token-0000-9876')
  await page.getByTestId('tg-token-save').click()
  await expect(page.getByTestId('tg-token-mask')).toHaveText('••••9876')
  await expect(page.locator('body')).not.toContainText('AAE-e2e-telegram-token')

  // Switched off again, and the token removed: the stack is left as it was.
  await page.getByTestId('tg-enabled').uncheck()
  await page.getByTestId('tg-save').click()
  await expect(card.getByText('Выключено')).toBeVisible()
  await card.getByRole('button', { name: 'Удалить' }).click()
  await page.getByTestId('tg-token-save').click()
  await expect(card.getByText('Не задан', { exact: true })).toBeVisible()

  // The history can be narrowed to Telegram codes.
  await page.getByRole('tab', { name: 'История' }).click()
  await page.getByTestId('sms-history-channel').selectOption('Telegram')
  await expect(page.getByTestId('sms-history')).toBeVisible()
})
