.PHONY: test

test:
	@chmod +x tests/test_k8s_cert_renew.sh
	@./tests/test_k8s_cert_renew.sh
