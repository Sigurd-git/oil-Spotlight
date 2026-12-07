import { dict, footerQuestions, pagePath, proCopy, RELEASES_URL, type Language } from '@/content/dict';
import { everythingCopy } from '@/content/search-reference';
import { siteURL } from './metadata';

export function faqSchema(questions: { q: string; a: string }[]) {
  return {
    '@type': 'FAQPage',
    mainEntity: questions.map(({ q, a }) => ({
      '@type': 'Question', name: q,
      acceptedAnswer: { '@type': 'Answer', text: a.replace(/\[([^\]]+)\]\([^)]+\)/g, '$1') },
    })),
  };
}

export function pageStructuredData(lang: Language, page: 'home' | 'pro' | 'everything-for-mac') {
  if (page === 'everything-for-mac') return { '@context': 'https://schema.org', ...faqSchema(everythingCopy[lang].faq) };
  if (page === 'pro') return { '@context': 'https://schema.org', ...faqSchema(proCopy[lang].faq) };
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'SoftwareApplication', name: 'oil-spotlight', description: dict[lang].description,
        url: siteURL + pagePath(lang), operatingSystem: 'macOS 14+', applicationCategory: 'UtilitiesApplication',
        downloadUrl: RELEASES_URL,
        image: `${siteURL}/assets/icon.png`,
        offers: [
          { '@type': 'Offer', name: 'oil-spotlight', price: 0, priceCurrency: lang === 'zh' ? 'CNY' : 'USD', url: RELEASES_URL },
        ],
      },
      faqSchema(footerQuestions(lang)),
    ],
  };
}

export function serializeStructuredData(data: unknown): string {
  return JSON.stringify(data).replace(/</g, '\\u003c');
}
