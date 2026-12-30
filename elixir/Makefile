.PHONY: help all setup deps build fmt fmt-check lint test coverage ci dialyzer e2e curriculum

.PHONY: curriculum-status curriculum-review curriculum-export curriculum-reset

MIX ?= mix

help:
	@echo "Targets: setup, deps, fmt, fmt-check, lint, test, coverage, dialyzer, e2e, curriculum, curriculum-status, curriculum-review, curriculum-export, curriculum-reset, ci"

curriculum:
	$(MIX) symphony \
	  --i-understand-that-this-will-be-running-without-the-usual-guardrails \
	  ./examples/curriculum/WORKFLOW.md

curriculum-status curriculum-review curriculum-export curriculum-reset:
	python3 examples/curriculum/review.py $(@:curriculum-%=%)

setup:
	$(MIX) setup

deps:
	$(MIX) deps.get

build:
	$(MIX) build

fmt:
	$(MIX) format

fmt-check:
	$(MIX) format --check-formatted

lint:
	$(MIX) lint

coverage:
	$(MIX) test --cover

test:
	$(MIX) test

dialyzer:
	$(MIX) deps.get
	$(MIX) dialyzer --format short

e2e:
	SYMPHONY_RUN_LIVE_E2E=1 $(MIX) test test/symphony_elixir/live_e2e_test.exs

ci:
	$(MAKE) setup
	$(MAKE) build
	$(MAKE) fmt-check
	$(MAKE) lint
	$(MAKE) coverage
	$(MAKE) dialyzer

all: ci
