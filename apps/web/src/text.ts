/** "awaiting_approval" -> "Awaiting approval": status words read as words, not capitals. */
export function sentence(value: string | null | undefined): string {
  const text = (value ?? '').replace(/_/g, ' ').trim().toLowerCase();
  return text ? text[0].toUpperCase() + text.slice(1) : '';
}
