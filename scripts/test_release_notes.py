import runpy
import unittest
from pathlib import Path

module = runpy.run_path(str(Path(__file__).with_name("release-notes.py")))


class ReleaseNotesTest(unittest.TestCase):
    def test_only_new_user_notes_are_published(self):
        before = "# Livros\n\n- Catálogo de livros.\n"
        after = before + "- Leia seu EPUB.\n- Reordene as categorias.\n"
        notes = module["new_notes"](before, after)
        self.assertEqual(notes, ["- Leia seu EPUB.", "- Reordene as categorias."])
        rendered = module["render_notes"]("v1.0.78", notes)
        self.assertIn("Novidades da versão 1.0.78", rendered)
        self.assertNotIn("Catálogo de livros", rendered)
        self.assertNotIn("Melhorias e correções", rendered)

    def test_do_not_invent_notes(self):
        self.assertIn("não foram publicadas", module["render_notes"]("v1.0.78", []))
