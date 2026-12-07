def handler(event, context):
    """Return the response used to verify the Lambda Function URL."""
    return {"statusCode": 200, "body": "Hello from Fixdepoy Lambda (versioned source deploy)"}
