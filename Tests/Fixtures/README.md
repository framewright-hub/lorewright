# Import fixtures

A short original story (2 chapters, 4 scenes, new names Tamsin Vey, Orrick Hale, Port Selwyn, Grey Lantern) in four formats. `The Ferry Novel.scriv` follows the Scrivener 3 layout (`.scrivx` binder, `Files/Data/<UUID>/content.rtf`); Word and RTF were made with `textutil`.

Check one by hand:

    open -n dist/Lorewright.app --args --sample --fresh --import "Tests/Fixtures/story.docx" --report /tmp/report.txt

Expected for each file: 4 scenes in 2 chapters as Book 3, and four Inbox proposals.
