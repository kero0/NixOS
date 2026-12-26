import importlib.util
import os
import unittest
from unittest.mock import AsyncMock

spec = importlib.util.spec_from_file_location("remote_pr_overviews", os.environ["PR_OVERVIEW_SCRIPT"])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

SHA = "a" * 40


class Response:
    def __init__(self, value):
        self.value = value

    def raise_for_status(self):
        pass

    def json(self):
        return self.value


class State:
    def __init__(self):
        self.threads = {}

    def thread(self, key):
        return self.threads.setdefault(key, {})

    def save(self):
        pass


class OverviewTests(unittest.IsolatedAsyncioTestCase):
    async def test_only_current_bot_review_markers_are_selected(self):
        prs = [
            {"number": 1, "user": {"login": "dependabot[bot]"}, "head": {"sha": SHA}},
            {"number": 2, "user": {"login": "other"}, "head": {"sha": SHA}},
            {"number": 3, "user": {"login": "dependabot[bot]"}, "head": {"sha": SHA}},
        ]

        async def get(path, **kwargs):
            if path.endswith("/pulls"):
                return Response(prs)
            if "/1/comments" in path:
                return Response([{"user": {"login": "github-actions[bot]"}, "body": f"<!-- docker-update-review:{SHA} -->"}])
            return Response([{"user": {"login": "other"}, "body": f"<!-- docker-update-review:{SHA} -->"}])

        client = type("Client", (), {"get": staticmethod(get)})()
        requests = [item async for item in module.review_requests(client, {})]
        self.assertEqual(requests, [(1, SHA)])
        requests = [item async for item in module.review_requests(client, {f"1:{SHA}": {"done": True}})]
        self.assertEqual(requests, [])

    async def test_overview_starts_resumable_chat_once(self):
        bot = object.__new__(module.Bot)
        bot.state = State()
        bot.space = type("Space", (), {"room": AsyncMock(return_value="!room:example.org")})()
        bot.locks = {}
        bot.default_model = "auto"
        bot.run_copilot = AsyncMock(return_value=(0, "Summary"))
        bot.reply = AsyncMock()
        client = type("Client", (), {
            "get": AsyncMock(return_value=Response({"state": "open", "head": {"sha": SHA}})),
        })()

        await bot.overview(client, 1, SHA)
        await bot.overview(client, 1, SHA)
        bot.space.room.assert_awaited_once()
        bot.run_copilot.assert_awaited_once()
        bot.reply.assert_awaited_once_with("!room:example.org", None, "Summary")
        self.assertTrue(bot.state.thread("!room:example.org:main")["started"])
        self.assertTrue(bot.state.thread("__docker_review_overviews__")[f"1:{SHA}"]["done"])

    async def test_failed_summary_retries_in_same_room(self):
        bot = object.__new__(module.Bot)
        bot.state = State()
        bot.space = type("Space", (), {"room": AsyncMock(return_value="!room:example.org")})()
        bot.locks = {}
        bot.default_model = "auto"
        bot.run_copilot = AsyncMock(side_effect=[(1, "failed"), (0, "Summary")])
        bot.reply = AsyncMock()
        client = type("Client", (), {
            "get": AsyncMock(return_value=Response({"state": "open", "head": {"sha": SHA}})),
        })()

        with self.assertRaises(RuntimeError):
            await bot.overview(client, 1, SHA)
        await bot.overview(client, 1, SHA)
        bot.space.room.assert_awaited_once()
        bot.reply.assert_awaited_once()

    async def test_stale_review_does_not_create_room(self):
        bot = object.__new__(module.Bot)
        bot.state = State()
        bot.space = type("Space", (), {"room": AsyncMock()})()
        client = type("Client", (), {
            "get": AsyncMock(return_value=Response({"state": "open", "head": {"sha": "b" * 40}})),
        })()
        await bot.overview(client, 1, SHA)
        bot.space.room.assert_not_awaited()


if __name__ == "__main__":
    unittest.main()
