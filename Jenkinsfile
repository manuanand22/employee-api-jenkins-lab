
pipeline {
    agent any

    environment {
        IMAGE_NAME = 'employee-api'
	IMAGE_DIGEST = ''
        CONTAINER_NAME = 'employee-api-ci'
        APP_PORT = '5001'
    }

    stages {

        stage('Checkout') {
            steps {
                checkout scm
                echo 'Source code checked out successfully'
            }
        }

        stage('Install Dependencies') {
            steps {
                sh '''
                    python3 -m venv .venv
                    .venv/bin/pip install --upgrade pip
                    .venv/bin/pip install -r requirements.txt
                '''
            }
        }

        stage('Unit Tests') {
            steps {
                sh '''
                    .venv/bin/pytest -v
                '''
            }
        }

        stage('Test Jenkins Credentials') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'docker-demo-credentials',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_PASS'
                    )
                ]) {
                    sh '''
                        if [ -n "$DOCKER_USER" ] && [ -n "$DOCKER_PASS" ]; then
                            echo "Jenkins credentials retrieved successfully!"
                        else
                            exit 1
                        fi
                    '''
                }
            }
        }

        stage('Build Docker Image') {
            steps {
                sh '''
		    docker build --pull --no-cache -t ${IMAGE_NAME}:${BUILD_NUMBER} .
                '''
            }
        }


	stage('Trivy Security Scan') {
	    steps {
		sh """
		    docker run --rm \
		        -v /var/run/docker.sock:/var/run/docker.sock \
		        -v trivy-cache:/root/.cache/ \
		        aquasec/trivy:0.76.2 \
		        image \
		        --scanners vuln \
		        --severity HIGH,CRITICAL \
		        --ignore-unfixed \
		        --exit-code 1 \
		        --no-progress \
		        ${IMAGE_NAME}:${BUILD_NUMBER}
		"""
	    }
	}


		stage('Generate SBOM') {
		    steps {
			sh '''
			    docker run --rm \
				-v /var/run/docker.sock:/var/run/docker.sock \
				-v trivy-cache:/root/.cache/ \
				-v jenkins_home:/var/jenkins_home \
				aquasec/trivy:0.76.2 \
				image \
				--format cyclonedx \
				--output "$WORKSPACE/employee-api-$BUILD_NUMBER-sbom.json" \
				employee-api:$BUILD_NUMBER
			'''

			archiveArtifacts artifacts: 'employee-api-*-sbom.json',
				         fingerprint: true
		    }
		}


		stage('Push Docker Image') {
		    steps {
			withCredentials([
			    usernamePassword(
				credentialsId: 'dockerhub-credentials',
				usernameVariable: 'DOCKERHUB_USER',
				passwordVariable: 'DOCKERHUB_TOKEN'
			    )
			]) {
			    sh '''
				set +x
				export DOCKER_CONFIG=$(mktemp -d)
				trap 'docker logout >/dev/null 2>&1 || true; rm -rf "$DOCKER_CONFIG"' EXIT

				printf '%s' "$DOCKERHUB_TOKEN" | docker login \
				    -u "$DOCKERHUB_USER" \
				    --password-stdin

				docker tag ${IMAGE_NAME}:${BUILD_NUMBER} \
				    "$DOCKERHUB_USER/employee-api:${BUILD_NUMBER}"

				docker push "$DOCKERHUB_USER/employee-api:${BUILD_NUMBER}"
			    '''
			}
		    }
		}


		stage('Retrieve Image Digest') {
		    steps {
			script {
			    withCredentials([
				usernamePassword(
				    credentialsId: 'dockerhub-credentials',
				    usernameVariable: 'DOCKERHUB_USER',
				    passwordVariable: 'DOCKERHUB_TOKEN'
				)
			    ]) {
				def repoDigest = sh(
				    script: """
				        docker image inspect \
				        "\$DOCKERHUB_USER/\$IMAGE_NAME:\$BUILD_NUMBER" \
				        --format '{{index .RepoDigests 0}}'
				    """,
				    returnStdout: true
				).trim()

				echo "Raw repository digest: ${repoDigest}"

				if (!repoDigest || !repoDigest.contains('@')) {
				    error("Could not retrieve a valid repository digest")
				}

				def digest = repoDigest.substring(repoDigest.indexOf('@') + 1)

				if (!digest.startsWith('sha256:')) {
				    error("Invalid image digest: ${digest}")
				}

				echo "Extracted digest: ${digest}"

				writeFile file: 'image-digest.txt', text: digest

				echo "Digest saved: ${readFile('image-digest.txt').trim()}"


			    }
			}
		    }
		}

		stage('Cosign Sign Image') {
	    steps {
		script {
		    def digest = readFile('image-digest.txt').trim()

		    if (!digest.startsWith('sha256:')) {
		        error("Invalid image digest: ${digest}")
		    }

		    withCredentials([
		        usernamePassword(
		            credentialsId: 'dockerhub-credentials',
		            usernameVariable: 'DOCKERHUB_USER',
		            passwordVariable: 'DOCKERHUB_TOKEN'
		        ),
		        file(
		            credentialsId: 'cosign-private-key',
		            variable: 'COSIGN_KEY_FILE'
		        ),
		        string(
		            credentialsId: 'cosign-password',
		            variable: 'COSIGN_PASSWORD'
		        )
		    ]) {
		        withEnv(["IMAGE_DIGEST=${digest}"]) {
		            sh '''
				    set +x
				    set -e

				    # Create temporary Docker credential storage
				    export DOCKER_CONFIG=$(mktemp -d)

				    # Always clean up credentials, even if signing fails
				    trap 'docker logout >/dev/null 2>&1 || true; rm -rf "$DOCKER_CONFIG"' EXIT

				    # Authenticate with Docker Hub
				    printf '%s' "$DOCKERHUB_TOKEN" | docker login \
				        -u "$DOCKERHUB_USER" \
				        --password-stdin

				    # Sign the immutable image digest
				    cosign sign --yes \
				        --key "$COSIGN_KEY_FILE" \
				        "$DOCKERHUB_USER/employee-api@$IMAGE_DIGEST"
				'''

		        }
		    }
		}
	    }
	}


		stage('Cosign Verify Image') {
		    steps {
			script {
			    def digest = readFile('image-digest.txt').trim()

			    withCredentials([
				file(
				    credentialsId: 'cosign-public-key',
				    variable: 'COSIGN_PUBLIC_KEY'
				)
			    ]) {
				withEnv(["IMAGE_DIGEST=${digest}"]) {
				    sh '''
				        set -e

				        echo "Jenkins public key fingerprint:"
				        sha256sum "$COSIGN_PUBLIC_KEY"

				        echo "Verifying image signature..."

				        cosign verify \
				            --key "$COSIGN_PUBLIC_KEY" \
				            "manuanand22/employee-api@$IMAGE_DIGEST"
				    '''
				}
			    }
			}
		    }
		}

      stage('Deploy and Verify') {
    steps {
        script {
            // Read the digest verified by the previous Cosign stage
            def digest = readFile('image-digest.txt').trim()

            if (!(digest ==~ /^sha256:[0-9a-f]{64}$/)) {
                error("Invalid image digest: ${digest}")
            }

            def deploymentImage =
                "manuanand22/employee-api@${digest}"

            echo "Verified deployment image: ${deploymentImage}"

            // Capture existing deployment for rollback
            echo "Checking existing deployment..."

            def previousImage = sh(
                script: 'docker inspect "$CONTAINER_NAME" --format "{{.Config.Image}}"',
                returnStdout: true
            ).trim()

            echo "Previous image captured: ${previousImage}"

            // Pull exact immutable image before stopping existing container
            sh """
                docker pull ${deploymentImage}
            """

            echo "Verified image pulled successfully."

            // Deploy new version
            def deployStatus = sh(
                script: """
                    docker rm -f ${CONTAINER_NAME} || true

                    docker run -d \
                        --name ${CONTAINER_NAME} \
                        -p ${APP_PORT}:5000 \
                        ${deploymentImage}

                    echo "Waiting for application health check..."

                    for i in \$(seq 1 15); do
                        if docker exec ${CONTAINER_NAME} python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/health', timeout=2)" 2>/dev/null; then
                            echo "Deployment successful!"
                            exit 0
                        fi

                        echo "Health check attempt \$i failed"
                        sleep 2
                    done

                    echo "Deployment health check failed"
                    exit 1
                """,
                returnStatus: true
            )

            // Rollback if deployment fails
            if (deployStatus != 0) {
                echo "Deployment failed. Starting rollback..."

                sh """
                    docker rm -f ${CONTAINER_NAME} || true

                    docker run -d \
                        --name ${CONTAINER_NAME} \
                        -p ${APP_PORT}:5000 \
                        ${previousImage}
                """

                def rollbackStatus = sh(
                    script: """
                        for i in \$(seq 1 15); do
                            if docker exec ${CONTAINER_NAME} python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/health', timeout=2)" 2>/dev/null; then
                                echo "Rollback successful! Previous version is healthy."
                                exit 0
                            fi

                            echo "Rollback health check attempt \$i failed"
                            sleep 2
                        done

                        echo "Rollback health check failed!"
                        exit 1
                    """,
                    returnStatus: true
                )

                if (rollbackStatus != 0) {
                    error("Deployment failed and rollback was unsuccessful!")
                }

                error("Deployment failed, but rollback completed successfully. Previous version restored: ${previousImage}")
            }

            echo "Deployment completed successfully!"
            echo "Deployed immutable image: ${deploymentImage}"
        }
    }
}

        stage('Deploy to Kubernetes') {
            steps {
                script {
                    // Use the immutable digest verified by Cosign
                    def digest = readFile('image-digest.txt').trim()

                    if (!(digest ==~ /^sha256:[0-9a-f]{64}$/)) {
                        error("Invalid image digest: ${digest}")
                    }

                    def deploymentImage =
                        "manuanand22/employee-api@${digest}"

                    echo "Deploying verified image to Kubernetes: ${deploymentImage}"

                    withCredentials([
                        string(
                            credentialsId: 'kubernetes-deployer-token',
                            variable: 'K8S_TOKEN'
                        ),
                        file(
                            credentialsId: 'employee-lab-ca',
                            variable: 'K8S_CA'
                        )
                    ]) {
                        withEnv(["DEPLOYMENT_IMAGE=${deploymentImage}"]) {
                            sh '''
                                set +x
                                set -eu

                                KUBECONFIG_FILE=$(mktemp)
                                trap 'rm -f "$KUBECONFIG_FILE"' EXIT

                                # Configure Kubernetes authentication
                                kubectl config --kubeconfig="$KUBECONFIG_FILE" set-cluster employee-lab \
                                  --server=https://employee-lab-control-plane:6443 \
                                  --certificate-authority="$K8S_CA" \
                                  --embed-certs=true

                                kubectl config --kubeconfig="$KUBECONFIG_FILE" set-credentials jenkins-deployer \
                                  --token="$K8S_TOKEN"

                                kubectl config --kubeconfig="$KUBECONFIG_FILE" set-context employee-lab \
                                  --cluster=employee-lab \
                                  --user=jenkins-deployer \
                                  --namespace=employee-api

                                kubectl config --kubeconfig="$KUBECONFIG_FILE" use-context employee-lab

                                # Capture the current image for rollback
                                PREVIOUS_IMAGE=$(kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                  get deployment employee-api \
                                  -o jsonpath='{.spec.template.spec.containers[?(@.name=="employee-api")].image}')

                                echo "Previous image: $PREVIOUS_IMAGE"

                                if [ -z "$PREVIOUS_IMAGE" ]; then
                                    echo "Could not determine previous image"
                                    exit 1
                                fi

                                # Deploy the new immutable image
                                kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                  set image deployment/employee-api \
                                  employee-api="$DEPLOYMENT_IMAGE"

                                # Verify rollout
                                if kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                  rollout status deployment/employee-api --timeout=180s; then

                                    echo "Kubernetes deployment successful!"

                                else
                                    echo "Deployment failed. Rolling back..."

                                    kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                      set image deployment/employee-api \
                                      employee-api="$PREVIOUS_IMAGE"

                                    kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                      rollout status deployment/employee-api --timeout=180s

                                    echo "Rollback completed. Previous image restored."
                                    exit 1
                                fi

                                # Final verification
                                echo "Final deployment status:"
                                kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                  get deployment employee-api

                                echo "Running Kubernetes pods:"
                                kubectl --kubeconfig="$KUBECONFIG_FILE" \
                                  get pods -l app=employee-api
                            '''
                        }
                    }
                }
            }
        }


        stage('Publish Latest Tag') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'dockerhub-credentials',
                        usernameVariable: 'DOCKERHUB_USER',
                        passwordVariable: 'DOCKERHUB_TOKEN'
                    )
                ]) {
                    sh '''
                        echo "$DOCKERHUB_TOKEN" | docker login \
                            -u "$DOCKERHUB_USER" \
                            --password-stdin

                        docker tag ${IMAGE_NAME}:${BUILD_NUMBER} \
                            "$DOCKERHUB_USER/employee-api:latest"

                        docker push "$DOCKERHUB_USER/employee-api:latest"

                        docker logout
                    '''
                }
            }
        }
    }

    post {
        success {
            echo 'CI/CD Pipeline completed successfully!'
        }

        failure {
            echo 'CI/CD Pipeline failed. Check deployment and rollback logs.'
        }
    }
}
