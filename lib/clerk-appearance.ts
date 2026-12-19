// Makes Clerk's prebuilt forms blend into TicX's existing auth card.
export const clerkAppearance = {
  variables: { colorPrimary: '#FF7A00', borderRadius: '0.75rem', fontFamily: 'inherit' },
  elements: {
    rootBox: 'w-full',
    cardBox: 'w-full shadow-none',
    card: 'w-full p-0 shadow-none bg-transparent',
    header: 'hidden',
    footer: 'bg-transparent',
    formButtonPrimary: 'bg-brand-blue hover:opacity-90 normal-case shadow-none'
  }
} as const;

// Only same-site paths are honoured as post-login destinations.
export function safeRedirect(dest?: string): string | undefined {
  return dest && dest.startsWith('/') && !dest.startsWith('//') ? dest : undefined;
}
