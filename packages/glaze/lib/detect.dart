/// Names the language of a text on request: `detectLanguage`.
///
/// Nothing else in the package calls it, so an application that does not
/// import this library does not carry it.
library;

export 'src/detect/detector.dart'
    show Detection, DetectionMethod, detectLanguage;
