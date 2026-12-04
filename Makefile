## Makefile

# Copyright (C) 2018-2019  Naoya Yamashita <conao3@gmail.com>

# This program is free software: you can redistribute it and/or modify
# it under the terms of the Affero GNU General Public License as
# published by the Free Software Foundation, either version 3 of the
# License, or (at your option) any later version.

# This program is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See the Affero GNU General Public License for more details.

# You should have received a copy of the Affero GNU General Public
# License along with this program.
# If not, see <https://www.gnu.org/licenses/>.

EMACS ?= emacs
BATCH = $(EMACS) -Q --batch -L .

.PHONY: all build lint test check clean

all: build

build:
	$(BATCH) --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile flylint.el

define checkdoc
(progn
  (require 'checkdoc)
  (checkdoc-current-buffer t)
  (when checkdoc-pending-errors
    (princ (with-current-buffer checkdoc-diagnostic-buffer (buffer-string)))
    (kill-emacs 1)))
endef

lint:
	$(BATCH) flylint.el --eval "$(strip $(checkdoc))"

test: build
	$(BATCH) -l flylint-tests.el -f ert-run-tests-batch-and-exit

check: lint test

clean:
	$(BATCH) --eval '(when (file-exists-p "flylint.elc") (delete-file "flylint.elc"))'
