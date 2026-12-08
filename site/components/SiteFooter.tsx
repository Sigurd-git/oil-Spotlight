import { commonCopy, dict, footerQuestions, proCopy, GITHUB_URL, RELEASES_URL, UPSTREAM_WEBSITE, pagePath, type Language } from '@/content/dict';
import { referenceCopy } from '@/content/search-reference';
import { privacyCopy } from '@/content/privacy';
import { changelogTitle } from '@/content/releases';

export function SiteFooter({ lang }: { lang: Language }) {
  const t = dict[lang];
  return <footer className="col end" id="notes">
    <div className="notes">
      {footerQuestions(lang).map(item => <div key={item.q}><b>{item.q === footerQuestions(lang)[1].q ? <a href={pagePath(lang, 'everything-for-mac')}>{item.q}</a> : item.q}</b><span>{item.a}</span></div>)}
    </div>
    <div className="legal"><span>{commonCopy.copyright}</span><small>{referenceCopy[lang].analytics}</small><span className="sp" /><a href={pagePath(lang, 'privacy')}>{privacyCopy[lang].title}</a><a href={pagePath(lang, 'changelog')}>{changelogTitle[lang]}</a><a href={UPSTREAM_WEBSITE + pagePath(lang, 'pro')}>{proCopy[lang].footer}</a><a href={UPSTREAM_WEBSITE + pagePath(lang, 'recover')}>{proCopy[lang].recover}</a><a href={pagePath(lang, 'syntax')}>{referenceCopy[lang].syntax}</a><a href={pagePath(lang, 'everything-for-mac')}>{referenceCopy[lang].everything}</a><a href={GITHUB_URL}>{t['legal.github']}</a><a href={RELEASES_URL}>{t['legal.download']}</a></div>
  </footer>;
}
