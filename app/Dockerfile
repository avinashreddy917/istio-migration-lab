FROM python:3.13-slim
WORKDIR /app
COPY app.py .
RUN chmod 644 app.py
USER 10001
EXPOSE 8080
CMD ["python", "app.py"]
