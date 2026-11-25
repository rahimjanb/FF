import { expect, test, type Page } from '@playwright/test'

// Settings → Integrations → «ИИ-анализ еды» against a REAL running backend. No API key is set or sent here; the
// connection check result is substituted in the browser only (a provider outage cannot be produced on demand).
// Requires ADMIN_PHONE / ADMIN_PASSWORD of an administrator allowed to manage integrations.
const adminPhone = process.env.ADMIN_PHONE
const adminPassword = process.env.ADMIN_PASSWORD

test.skip(!adminPhone || !adminPassword, 'Set ADMIN_PHONE and ADMIN_PASSWORD')

async function openCard(page: Page) {
  await page.goto('/login')
  await page.getByLabel('Номер телефона').fill(adminPhone!)
  await page.getByLabel('Пароль').fill(adminPassword!)
  await page.getByRole('button', { name: 'Войти' }).click()
  await expect(page.getByRole('heading', { name: 'Обзор' })).toBeVisible()
  await page.getByRole('link', { name: 'Настройки' }).click()
  await page.getByRole('link', { name: 'Интеграции' }).click()
  const card = page.getByTestId('ai-settings')
  await expect(card.getByRole('heading', { name: 'ИИ-анализ еды' })).toBeVisible()
  return card
}

test('ai settings: a monthly budget with cents is saved', async ({ page }) => {
  const card = await openCard(page)
  const budget = card.getByTestId('ai-budget')
  const before = await budget.inputValue()

  // Was: step 1 made the browser refuse 12.5 and the form was silently not sent.
  await budget.fill('12.5')
  await card.getByTestId('ai-save').click()
  await expect(card.getByText('Сохранено. Изменения уже действуют в приложении.')).toBeVisible()
  await expect(budget).toHaveValue('12.5')

  await budget.fill(before)
  await card.getByTestId('ai-save').click()
  await expect(card.getByText('Сохранено. Изменения уже действуют в приложении.')).toBeVisible()
  await expect(budget).toHaveValue(before)
})

test('ai settings: a provider outage in the connection check is explained', async ({ page }) => {
  await page.route('**/api/admin/ai', async route => {
    if (route.request().method() !== 'GET') return route.continue()
    const response = await route.fetch()
    const settings = await response.json()
    const step = (name: string, model: string) => ({
      step: name, model, ok: false, durationMs: 640, answer: null, errorCode: 'ai_unavailable', providerStatus: 503,
      providerCode: 'server_error', billing: false, detail: 'OpenAI 503 server_error: The server is overloaded.',
    })
    settings.lastCheck = {
      at: new Date().toISOString(), provider: 'OpenAI', ok: false,
      steps: [step('vision', 'gpt-6.1-terra'), step('chat', 'gpt-6.2-sol')],
    }
    await route.fulfill({ response, json: settings })
  })
  const card = await openCard(page)
  const result = card.getByTestId('ai-check-result')
  await expect(result.getByText('Подключение не работает')).toBeVisible()
  // Was: «Ошибка при обращении к провайдеру.» — nothing about whose side the problem is on.
  await expect(result.getByText(/Сервис провайдера временно не работает/)).toHaveCount(2)
})
