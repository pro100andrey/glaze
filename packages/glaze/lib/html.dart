/// Turns highlighted code into HTML: `writeHtml` and `renderHtml`.
///
/// Nothing else in the package calls them, so an application that does not
/// import this library does not carry them.
library;

export 'src/render/html.dart'
    show checkHtmlClassPrefix, defaultHtmlClassPrefix, renderHtml, writeHtml;
