def handler(event, context):
    """Return the response from the Lambda sample used in the S3 copy test."""
    return {"statusCode": 200, "body": "Hello from Fixdepoy Lambda (versioned source deploy)"}
