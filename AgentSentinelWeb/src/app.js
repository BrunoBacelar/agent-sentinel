const content = __TRANSLATIONS__;
const language = document.documentElement.lang.startsWith('pt') ? 'pt' : document.documentElement.lang.startsWith('es') ? 'es' : 'en';
document.getElementById('language').value = language;
document.getElementById('language-form')?.addEventListener('submit', event => {
  event.preventDefault();
  const lang = document.getElementById('language').value;
  const route = lang === 'pt' ? '/' : '/' + lang + '/';
  const suffix = document.body.dataset.page || '';
  window.location.assign(route + suffix + window.location.hash);
});
