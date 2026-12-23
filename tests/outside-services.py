"""Checks the calls to AWS and OpenRouter, with stand-ins for both and pretend keys."""

import json
import os

import httpx
from botocore.stub import ANY, Stubber

from app.models.schemas import SimulationRequest
from app.services.ai_service import AIInsightsService
from app.services.aws_pricing_service import AWSPricingService
from app.services.simulation_service import simulation_service

os.environ.update(AWS_ACCESS_KEY_ID="pretend", AWS_SECRET_ACCESS_KEY="pretend", OPENROUTER_API_KEY="pretend")

pricing = AWSPricingService()
offer = {"terms": {"OnDemand": {"a": {"priceDimensions": {"b": {"pricePerUnit": {"USD": "0.123"}}}}}}}
with Stubber(pricing.client) as aws:
    aws.add_response(
        "get_products",
        {"PriceList": [json.dumps(offer)]},
        {"ServiceCode": "AmazonEC2", "Filters": ANY, "MaxResults": 10},
    )
    assert pricing.get_price("m5.large", "eu-north-1") == 0.123, "the price from AWS is not used"


def openrouter(self, request):
    assert request.url == "https://openrouter.ai/api/v1/chat/completions"
    assert request.headers["authorization"] == "Bearer pretend"
    assert "eu-central-1" in json.loads(request.content)["messages"][0]["content"]
    return httpx.Response(200, json={"choices": [{"message": {"content": "Move to Montreal"}}]})


httpx.HTTPTransport.handle_request = openrouter
simulation = simulation_service.run_simulation(
    SimulationRequest(instance_type="m5.large", current_region="eu-central-1")
)
insights, provider, _ = AIInsightsService().generate_insights(simulation)
assert (insights, provider) == ("Move to Montreal", "openrouter"), "the answer from OpenRouter is not used"
