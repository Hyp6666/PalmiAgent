"""Editable Office files for Palmi's on-device Python runtime."""
from .author import create_slides, create_word
from .structure import arrange_slides, edit_paragraphs, paragraphs
from .package import atomic_output, patch, runs

__all__ = ["create_word", "create_slides", "runs", "patch", "atomic_output", "arrange_slides", "edit_paragraphs", "paragraphs"]
