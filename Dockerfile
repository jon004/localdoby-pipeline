FROM public.ecr.aws/lambda/python:3.12

# Install system dependencies required for psycopg2 (libpq)
# Amazon Linux 2023 uses dnf instead of yum
RUN dnf install -y gcc postgresql-devel && \
    dnf clean all

# Copy requirements and install
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy application code from src/ to the Lambda task root
COPY ./src ${LAMBDA_TASK_ROOT}

# The handler points to app.lambda_handler
CMD ["app.lambda_handler"]
