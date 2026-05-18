import ast
import sys

def check_syntax(filepath):
    try:
        with open(filepath, 'r') as f:
            source = f.read()
        ast.parse(source)
        print(f"Syntax OK: {filepath}")
    except SyntaxError as e:
        print(f"Syntax Error in {filepath}: {e}")
        sys.exit(1)

if __name__ == "__main__":
    check_syntax("api/function_app.py")
    check_syntax("worker/worker.py")
