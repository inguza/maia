[
  {
    "name":"shell-exec",
    "description": "Execute a shell script on the host system. The script may contain multiple commands and lines. Execution may require approval (see pre-approved command list) and in such case a pending change is created instead. This tool cannot be used with the core-pipe tool.",
    "effects": ["limited-exec"],
    "command": "shell-exec.sh",
    "inputSchema": {
      "type": "object",
      "properties": {
        "script": {
          "type": "string",
          "description": "Script to execute."
        }
      },
      "required": ["script"],
      "additionalProperties": false
    }
  },
  {
    "name": "command-exec",
    "description":"Execute a command. The command may require approval (see pre-approved command list) and in such case a pending execution change is created instead. May be used with the core-pipe tool if the command is pre-approved.",
    "effects": ["limited-exec"],
    "command": "command-exec.sh",
    "inputSchema": {
      "type": "object",
      "properties": {
        "command": {
          "type": "string",
          "description":"The command string to execute. Pathname patterns (extglob) are expanded before execution. Any other character are ordinary argument characters, not operators."
        }
      },
      "required": ["command"],
      "additionalProperties": false
    }
  }
]
