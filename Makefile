.PHONY: init build up down restart status simulator test clean
init build up down status simulator:
	python3 scripts/stack.py $@
restart:
	python3 scripts/stack.py recreate
test:
	python3 tests/integration.py
clean:
	rm -rf platform/_build platform/deps livebook/kino_reprint/_build livebook/kino_reprint/deps modules/rust/target
	find scripts tests runner edge modules/python -type d -name __pycache__ -prune -exec rm -rf {} +
