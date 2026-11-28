"""List contract cases using the installed upstream harness's CONTRACT.yaml loader."""
import json

from posthog_test_harness.contract import ContractExecutor


def main():
    cases = []
    for suite, definition in ContractExecutor().get_test_suites().items():
        for category, group in definition["categories"].items():
            for test in group["tests"]:
                name = f"{category}.{test['name']}"
                if test.get("cases") is None:
                    cases.append(f"{suite}.{name}")
                else:
                    # Fixture sources and their case IDs belong to the installed harness.
                    # Older harnesses have no fixture expansion helper or parametrized tests.
                    from posthog_test_harness.tests.suites.contract_suite import _expand_cases

                    cases.extend(f"{suite}.{case}" for case, _ in _expand_cases(name, test))
    print(json.dumps(sorted(cases), indent=2))


if __name__ == "__main__":
    main()
