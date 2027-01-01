FROM python:3.13-alpine
RUN apk add --no-cache openssl ca-certificates
COPY update-web.py /app/update-web.py
ENTRYPOINT ["python","-u","/app/update-web.py"]
CMD ["--interval","21600"]
