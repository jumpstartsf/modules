import copy
import unittest

import yaml

import build


class Catalog(unittest.TestCase):
    def setUp(self):
        self.cat = yaml.safe_load((build.ROOT / "catalog/catalog.yaml").read_text())

    def expect(self, message):
        self.assertTrue(any(message in p for p in build.problems(self.cat, build.ROOT)), message)

    def test_a_module_must_be_listed(self):
        del self.cat["modules"]["aws-siem"]
        self.expect("modules/aws-siem isn't in the catalog")

    def test_cost_and_needs_must_be_written(self):
        for key in ("cost", "needs"):
            cat = copy.deepcopy(self.cat)
            del cat["modules"]["cf-pages"][key]
            self.assertIn(f"cf-pages: {key} is missing. Write an empty one when there is none", build.problems(cat, build.ROOT))

    def test_a_paid_resource_must_have_a_cost(self):
        self.cat["modules"]["aws-postgres"]["cost"].pop(0)
        self.expect("aws-postgres: say what aws_db_instance costs")

    def test_an_input_from_another_module_must_be_a_need(self):
        del self.cat["modules"]["aws-ecs-service"]["needs"]["aws-ecs-platform"]
        self.expect("aws-ecs-service: variables.tf takes something from aws-ecs-platform")

    def test_needs_must_exist_and_not_loop(self):
        self.cat["modules"]["aws-bootstrap"]["needs"] = {"aws-sso": "x", "aws-nothing": "x"}
        self.expect("needs aws-nothing, which isn't in the catalog")
        self.expect("aws-bootstrap: needs itself")

    def test_a_golden_path_must_be_listed(self):
        del self.cat["golden_paths"]["redis"]
        self.expect("golden_paths.redis in defaults.yaml isn't in the catalog")

    def test_costs_add_up(self):
        lines = [{"month": 1.4}, {"month": [1, 3]}, {"month": {"dev": 0, "prod": 2}}, {"price": "by use"}]
        self.assertEqual(build.usd(build.total(lines, "dev")), "$2 to $4")
        self.assertEqual(build.usd(build.total(lines, "prod")), "$4 to $6")
        self.assertEqual([build.usd((n, n)) for n in (0, 0.4, 12.6)], ["$0", "Under $1", "$13"])

    def test_a_path_without_modules_can_cost_by_use(self):
        self.cat["golden_paths"]["dev_setup"]["usage"] = "$1 per 1,000 calls"
        page = build.paths_page(self.cat)
        self.assertIn("**Cost a month:** $0, plus $1 per 1,000 calls", page)
        self.assertIn("| [Dev container](#dev-container) | $0, plus use | $0, plus use |", page)

    def test_what_the_stack_builds_is_not_a_need(self):
        redis = self.cat["golden_paths"]["redis"]
        self.assertNotIn("env-vpc", build.path_needs(self.cat, redis))
        self.assertIn("aws-organization", build.path_needs(self.cat, redis))
        redis["builds"] = []
        self.assertIn("env-vpc", build.path_needs(self.cat, redis))

    def test_what_comes_first_is_in_order(self):
        modules = self.cat["modules"]
        order = build.in_order(modules, build.needed(modules, "aws-ecs-service"))
        self.assertLess(order.index("aws-organization"), order.index("env-vpc"))
        self.assertLess(order.index("env-vpc"), order.index("aws-ecs-platform"))


if __name__ == "__main__":
    unittest.main()
