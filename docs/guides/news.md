# News rendering

Check news wrapping with five long headlines in a 400 × 320 tile at 100% text scale. Fewer headlines give each row extra height and can hide a regression where vertical insets leave too little room for the second line.

Use a nonbreaking space before the bracketed publisher. A regular space lets SwiftUI wrap the publisher onto a line by itself. When the headline overflows, middle truncation keeps the publisher visible at the end.
