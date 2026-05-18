import unittest
from unittest.mock import MagicMock
import json
import os

# Mocking environment variables before importing app
os.environ["SERVICE_BUS_NAMESPACE"] = "mock-sb"
os.environ["STORAGE_ACCOUNT_URL"] = "https://mock.blob.core.windows.net"
os.environ["STORAGE_ACCOUNT_NAME"] = "mockstg"
os.environ["ALLOWED_ORIGINS"] = "*"

# Mock azure-functions
import azure.functions as func

class TestValidation(unittest.TestCase):
    def test_get_cors_headers(self):
        from function_app import get_cors_headers
        headers = get_cors_headers("http://localhost:3000")
        self.assertEqual(headers["Access-Control-Allow-Origin"], "http://localhost:3000")

    def test_allowed_extensions(self):
        from function_app import ALLOWED_EXTENSIONS
        self.assertIn(".jpg", ALLOWED_EXTENSIONS)
        self.assertIn(".png", ALLOWED_EXTENSIONS)
        self.assertNotIn(".exe", ALLOWED_EXTENSIONS)

if __name__ == "__main__":
    unittest.main()
